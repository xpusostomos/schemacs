(define-library (schemacs net tramp)
  ;; GNU Emacs's `lisp/net/tramp.el' - in the file's order.  This is the
  ;; first tranche: the user options and variables, the file name syntax
  ;; machinery, the file name format builders and the internal
  ;; representation and parsing functions.
  ;;
  ;; Named departures and gaps:
  ;;   * Every `defcustom' is a starred `define-custom` parameter, read by
  ;;     calling it (`(*tramp-syntax*)').  `tramp-mode',
  ;;     `tramp-methods', the syntax variables (`tramp-prefix-format' and
  ;;     its siblings), `tramp-local-host-names' and the other plain
  ;;     `defvar's are plain `define's.
  ;;   * `tramp-temp-buffer-file-name' is a `defvar-local' in Emacs; here
  ;;     a buffer-local accessor pair (`tramp-temp-buffer-file-name' /
  ;;     `set!tramp-temp-buffer-file-name') over a parameter default, and
  ;;     `permanent-local` is put on the symbol.
  ;;   * `tramp-file-name` (the `cl-defstruct`), `tramp-null-hop`,
  ;;     `tramp-file-name-user-domain`/`-host-port`,
  ;;     `tramp-prefix-domain-format`/`tramp-prefix-port-format`,
  ;;     `tramp-file-name-unify`, `tramp-file-name-equal-p`,
  ;;     `tramp-current-connection`, `tramp-inhibit-progress-reporter`
  ;;     and `tramp-temp-name-prefix` are defined by the lower libraries
  ;;     (`tramp-message`, `tramp-compat`) and imported and re-exported
  ;;     here; their seams are installed with the implementations below.
  ;;   * `tramp-tramp-file-p`, `tramp-dissect-file-name`,
  ;;     `tramp-get-default-directory`, `tramp-get-connection-buffer` and
  ;;     `tramp-get-buffer-string` are named here and installed on the
  ;;     `tramp-message` seams as this library loads.
  ;;   * `tramp--with-startup` is a list of thunks run at the end of the
  ;;     library; the syntax variables are initialised by the same
  ;;     `tramp-set-syntax` call Emacs runs at the end of tramp.el.
  ;;   * w32 / Android-only branches that depend on `system-type` are
  ;;     written with `system-type` (imported from `startup.scm`, always
  ;;     `gnu/linux`); `tramp-restricted-shell-hosts-alist` is the
  ;;     non-Windows nil.
  ;;   * `tramp-register-file-name-handlers` is installed as the
  ;;     syntax startup hook here; `tramp-cleanup-all-buffers` and
  ;;     `tramp-cleanup-all-connections` remain seams until
  ;;     `tramp-cmds.el` is ported.
  ;;   * This second tranche adds the progress/timeout macros and the
  ;;     Config Manipulation Functions.  The operation-handler registry
  ;;     (`tramp--operation-functions`) stands in for Emacs's function
  ;;     obarray: every operation symbol a backend names is a registered
  ;;     procedure.  `tramp-add-external-operation` records advice but
  ;;     cannot install it on a primitive (the file primitives are plain
  ;;     procedures, not symbol function cells); the handler dispatch
  ;;     wiring in the file primitives is still pending, so
  ;;     `tramp-exists-file-name-handler` answers t only for primitives
  ;;     that already consult `find-file-name-handler`.
  ;;   * `tramp-mode` is the parameter `*tramp-mode*` (Emacs `let`-binds
  ;;     it in `without-remote-files'); `tramp-inhibit-progress-reporter`
  ;;     is exported under its starred parameter name
  ;;     `*tramp-inhibit-progress-reporter*`.
  ;;   * `make-symbol` is `gensym`; `buffer-undo-list` is
  ;;     `buffer-disable-undo`.
  ;;   * This third tranche adds the completion-mode file name handlers and
  ;;     their parsers (`tramp.el:2981'-`:3718'`).
  ;;     `tramp-fnac-add-trailing-slash` and `tramp--last-hop-directory`
  ;;     are `let`-bound in Emacs, so here they are parameters
  ;;     (`*tramp-fnac-add-trailing-slash*`, `*tramp--last-hop-directory*`).
  ;;     Emacs funcalls the parser symbols in `tramp-completion-function-alist`
  ;;     through the function obarray; here they are registered in
  ;;     `tramp--completion-functions` with
  ;;     `tramp-register-completion-function!`, and the seven completion
  ;;     handlers are registered in `tramp--operation-functions` as the
  ;;     other file operations are.
  ;;     `tramp-skeleton-file-name-all-completions` binds `v` and
  ;;     `localname` with a direct `let*` instead of the nested
  ;;     `with-parsed-tramp-file-name` macro (the same accessors).
  ;;     `tramp-methods` carries only the default-method marker until
  ;;     `tramp-sh.el` loads, so method completions are stunted until then.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (scheme char) string-upcase)
    (only (guile) while logand ash delq datum->syntax with-syntax quasisyntax
          syntax syntax->datum syntax-case unsyntax unsyntax-splicing
          eval-when hashq-ref hashq-set! hashq-remove! most-positive-fixnum
          caddr cdddr cadddr cddddr logior eval current-module make-symbol
          catch throw inexact->exact u32vector->list random)
    (only (schemacs custom) define-custom defgroup custom-initialize-default)
    (only (schemacs cus-edit) customize-save-variable)
    (only (schemacs core gv) setf)
    (only (schemacs core nadvice) add-function remove-function)
    (only (schemacs core subr-x) and-let* if-let* string-join thread-last
          when-let*)
    (only (schemacs core syntax-macros) dolist push pop)
    (only (schemacs core timer)
          *timer-list* *timer-idle-list* with-timeout with-timeout-suspend
          with-timeout-unsuspend run-at-time cancel-timer)
    (only (schemacs core seq) seq-some seq-union seq-uniq seq-keep
          seq-difference)
    (only (schemacs command) define-command with-local-quit
          *read-string-function*)
    (only (schemacs core rx) rx rx-to-string)
    (only (schemacs startup) system-type)
    (only (schemacs fns)
          concat %length mapcar mapc nth %assq %assoc rassq length>
          %substring substring-no-properties string-equal symbol-name
          string-search delete nreverse hash-table-p hash-table-count
          make-hash-table mapconcat plist-get ntake take nthcdr string<
          identity sort length= compare-strings)
    (only (schemacs subr)
          last ignore ignore-errors error-message-string user-error
          signal condition-case ignore-error
          string-prefix-p string-suffix-p replace-regexp-in-string
          search-forward-regexp search-backward-regexp string-trim
          string-trim-left rassq-delete-all
          with-temp-buffer add-to-list alist-get add-hook remove-hook
          copy-tree make-progress-reporter progress-reporter-update
          progress-reporter-done zerop string-replace string-split
          string-or-null-p run-hooks run-hook-with-args-until-success
          split-string flatten-tree shell-quote-argument)
    (only (schemacs data) natnump string-to-number stringp functionp symbolp
          aref floatp numberp mod)
    (only (schemacs editfns)
          format format-message message current-message system-name
          user-login-name user-uid group-gid group-name
          buffer-string *inhibit-message* propertize
          point point-min point-max goto-char eobp forward-line
          line-end-position line-beginning-position buffer-substring
          buffer-substring-no-properties delete-region save-excursion
          mark-marker narrow-to-region widen save-restriction
          with-temp-message)
    (only (schemacs lread) read-from-string)
    (only (schemacs buffer)
          current-buffer get-buffer get-buffer-create bufferp buffer-name
          major-mode *kill-buffer-hook*
          buffer-live-p buffer-local-value set-buffer-local-value!
          set!buffer-default-directory call-with-buffer-local
          with-current-buffer default-directory buffer-file-name
          set!buffer-file-name *case-fold-search*
          *inhibit-read-only*
          barf-if-buffer-read-only set!buffer-read-only erase-buffer
          set-buffer-modified-p local-variable-p generate-new-buffer)
    (only (schemacs filelock)
          create-lockfiles *create-lockfiles* lock-file unlock-file
          file-locked-p buffer-file-truename)
    (only (schemacs fileio)
          file-acl set-file-acl file-selinux-context
          set-file-selinux-context)
    (only (schemacs userlock)
          ask-user-about-lock ask-user-about-supersession-threat
          userlock--handle-unlock-error)
    (only (schemacs files)
          expand-file-name file-local-name file-name-quote file-name-unquote
          file-name-quoted-p executable-find
          write-region kill-buffer file-exists-p file-writable-p
          *temporary-file-directory* *auto-save-default*
          *auto-save-file-name-transforms*
          make-auto-save-file-name with-file-modes
          make-lock-file-name *remote-file-name-inhibit-locks*
          file-extended-attributes set-file-extended-attributes
          default-file-modes make-directory abbreviate-file-name
          file-local-copy file-truename file-relative-name delete-file
          delete-directory insert-directory insert-file-contents
          find-backup-file-name get-file-buffer copy-directory file-equal-p
          file-in-directory-p file-name-sans-versions make-nearby-temp-file
          temporary-file-directory insert-file-contents-literally
          move-file-to-trash directory-empty-p auto-save-file-name-p
          null-device *delete-by-moving-to-trash*
          *remote-file-name-inhibit-delete-by-moving-to-trash*
          *remote-file-name-access-timeout*
          *remote-file-name-inhibit-cache*
          directory-abbrev-apply directory-abbrev-make-regexp
          backup-directory-alist make-backup-files backup-inhibited
          *ls-lisp-use-insert-directory-program*
          *find-file-not-found-functions* make-temp-file
          rename-uniquely %mode-function
          y-or-n-p)
    (only (schemacs fileio)
          *file-name-handler-alist*
          *inhibit-file-name-handlers* *inhibit-file-name-operation*
          directory-file-name file-name-absolute-p file-directory-p
          file-name-case-insensitive-p file-readable-p file-name-concat
          file-accessible-directory-p file-readable-p file-executable-p
          file-regular-p file-symlink-p file-modes set-file-modes
          set-file-times file-newer-than-file-p file-name-as-directory
          file-name-directory file-name-nondirectory copy-file rename-file
          make-symbolic-link add-name-to-file set-visited-file-modtime
          verify-visited-file-modtime visited-file-modtime make-directory-internal
          make-temp-file-internal make-temp-name file-user-uid file-group-gid
          file-system-info substitute-in-file-name
          find-file-name-handler directory-name-p access-file)
    (only (schemacs marker) set-marker)
    (only (schemacs diredc)
          directory-files directory-files-and-attributes
          file-name-completion file-name-all-completions file-attributes
          file-attribute-type file-attribute-modes
          file-attribute-user-id file-attribute-group-id
          file-attribute-modification-time
          *completion-ignored-extensions*)
    (only (schemacs files-x)
          hack-connection-local-variables
          hack-connection-local-variables-apply
          connection-local-criteria-for-default-directory
          connection-local-variables-alist)
    (only (schemacs format-spec) format-spec format-spec-make)
    (only (schemacs symbol-props) get put)
    (only (schemacs env) getenv setenv setenv-internal substitute-env-vars
          *process-environment*)
    (only (schemacs textprop) text-property-not-all text-property-any)
    (only (schemacs ls-lisp) ls-lisp-set-options *ls-lisp-emulation*
          *ls-lisp-ignore-case* *ls-lisp-dirs-first* *ls-lisp-verbosity*
          *ls-lisp-use-string-collate*)
    (only (schemacs search) string-match-p string-match match-string
          match-beginning match-end looking-at replace-match save-match-data
          regexp-quote re-search-forward)
    (only (schemacs syntax) skip-chars-forward)
    (only (schemacs process) processp get-process get-buffer-process
          process-get process-put process-buffer process-command
          process-live-p make-process start-process
          set-process-query-on-exit-flag
          start-file-process process-file list-system-processes
          process-attributes *process-connection-type*
          start-file-process-shell-command process-file-shell-command
          process-filter set-process-filter process-sentinel
          set-process-sentinel process-list kill-process
          process-status process-exit-status process-send-string
          accept-process-output interrupt-process delete-process)
    (only (schemacs dispnew) noninteractive *cursor-in-echo-area*)
    (only (schemacs keyboard) sit-for)
    (only (schemacs simple) buffer-disable-undo string-empty-p
          *non-essential* *process-file-side-effects* keyboard-quit
          push-mark mark shell-command-buffer-name
          shell-command-buffer-name-async async-shell-command-mode)
    (only (schemacs minibuffer) *minibuffer-completing-file-name*
          *read-file-name-completion-ignore-case* yes-or-no-p
          *enable-recursive-minibuffers*
          shell-command-save-pos-or-erase shell-command-set-point-after-cmd
          display-message-or-buffer shell-command-sentinel
          *async-shell-command-buffer* *async-shell-command-display-buffer*
          *async-shell-command-width*
          *shell-command-process-filter-function*)
    (only (schemacs minibuf) all-completions try-completion
          *completion-regexp-list*)
    (only (schemacs auth-source) auth-source-search *auth-source-do-cache*
          auth-source-netrc-parse-all auth-source-forget
          auth-source-format-cache-entry *auth-sources*
          *auth-source-creation-prompts*)
    (only (schemacs password-cache) password-read password-cache-add)
    (only (schemacs international mule-conf)
          *password-word-equivalents* *password-colon-equivalents*)
    (only (schemacs ansi-color) ansi-color-control-seq-regexp)
    (only (schemacs coding) *file-coding-system-alist*
          coding-system-list *last-coding-system-used*
          decode-coding-string)
    (only (schemacs callproc) call-process call-process-region
          process-lines)
    (only (schemacs buffer-text) code-point->char)
    (only (schemacs calendar time-date) seconds-to-time)
    (only (schemacs net trampver) tramp-inside-emacs)
    (only (schemacs eval) debug-ignored-errors funcall)
    (only (schemacs timefns) current-time time-convert time-less-p
          time-equal-p time-subtract float-time)
    (only (schemacs casefiddle) upcase capitalize)
    (only (schemacs xdisp) *message-log-max* file-remote-p redisplay)
    (only (schemacs filenotify) file-notify-rm-watch)
    (only (schemacs window) display-buffer pop-to-buffer save-window-excursion)
    (only (schemacs frame) *set-message-function* *clear-message-function*)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs core warnings) display-warning)
    (only (schemacs hook-table) register-hook!)
    (only (schemacs net tramp-compat)
          tramp-compat-funcall tramp-compat-password-colon-equivalents
          tramp-compat-auth-info-password
          tramp-temp-name-prefix tramp-unload-hook
          tramp-compat-temporary-file-directory
          tramp-compat-make-temp-file tramp-compat-make-temp-name
          tramp-compat-connection-local-p
          tramp-compat-connection-local-value)
    (only (schemacs net tramp-message)
          make-tramp-file-name tramp-file-name-p tramp-null-hop
          tramp-file-name-method tramp-file-name-user tramp-file-name-domain
          tramp-file-name-host tramp-file-name-port tramp-file-name-localname
          tramp-file-name-hop copy-tramp-file-name
          tramp-file-name-unify
          tramp-file-name-user-domain tramp-file-name-host-port
          tramp-prefix-domain-format tramp-prefix-port-format
          *tramp-current-connection* tramp-current-connection
          set!tramp-current-connection
          *tramp-inhibit-progress-reporter*
          *tramp-get-connection-buffer-function*
          *tramp-get-buffer-string-function*
          *tramp-file-name-unify-function*
          *tramp-dissect-file-name-function*
          *tramp-tramp-file-p-function*
          *tramp-get-default-directory-function*
          *tramp-file-name-equal-p-function*
          *tramp-verbose*
          with-tramp-debug-message
          tramp-user-error tramp-error tramp-message tramp-warning
          tramp-error-with-buffer
          tramp-backtrace)
    (only (schemacs net tramp-cache)
          tramp-cache-undefined
          tramp-connection-property-p tramp-get-connection-property
          tramp-set-connection-property tramp-flush-connection-property
          tramp-flush-connection-properties
          *tramp-cache-read-persistent-data*
          with-tramp-saved-connection-properties
          with-tramp-file-property with-tramp-connection-property
          with-tramp-saved-file-properties
          tramp-file-property-p tramp-get-file-property
          tramp-set-file-property tramp-flush-file-properties
          tramp-flush-directory-properties
          tramp-suppress-remote-file-name-inhibit-cache
          tramp-parse-connection-properties
          tramp-cache-data
          *tramp-make-tramp-file-name-function*
          *tramp-file-local-name-function*
          *tramp-get-method-parameter-function*))

  (export *tramp-backup-directory-alist* *tramp-auto-save-directory*
          *tramp-encoding-shell* *tramp-encoding-command-switch*
          *tramp-encoding-command-interactive* *tramp-mode* tramp-system-name
          tramp-methods
          *tramp-default-method* *tramp-default-method-alist*
          tramp-default-method-marker
          *tramp-default-user* *tramp-default-user-alist*
          *tramp-default-host* *tramp-default-host-alist*
          *tramp-default-proxies-alist* *tramp-save-ad-hoc-proxies*
          *tramp-show-ad-hoc-proxies* *tramp-restricted-shell-hosts-alist*
          tramp-local-host-names *tramp-local-host-regexp*
          tramp-completion-function-alist
          tramp-echo-mark-marker tramp-echo-mark-marker-length
          tramp-echo-mark tramp-echoed-echo-mark-regexp
          *tramp-local-end-of-line* *tramp-rsh-end-of-line*
          *tramp-keyboard-interactive-authentication-prompt-regexp*
          *tramp-login-prompt-regexp* *tramp-shell-prompt-pattern*
          *tramp-password-prompt-regexp* *tramp-otp-password-prompt-regexp*
          *tramp-wrong-passwd-regexp* *tramp-fingerprint-prompt-regexp*
          *tramp-yesno-prompt-regexp* *tramp-yn-prompt-regexp*
          *tramp-terminal-type* *tramp-terminal-prompt-regexp*
          *tramp-antispoof-regexp*
          *tramp-security-key-confirm-regexp*
          *tramp-security-key-confirmed-regexp*
          *tramp-security-key-timeout-regexp*
          *tramp-security-key-pin-regexp*
          *tramp-operation-not-permitted-regexp* *tramp-copy-failed-regexp*
          *tramp-process-alive-regexp*
          tramp-temp-name-prefix tramp-temp-buffer-name
          tramp-temp-buffer-file-name set!tramp-temp-buffer-file-name
          *tramp-syntax* tramp-set-syntax tramp-syntax-values
          tramp-lookup-syntax
          tramp-prefix-format-alist tramp-build-prefix-format
          tramp-prefix-format tramp-build-prefix-regexp tramp-prefix-regexp
          tramp-method-regexp-alist tramp-build-method-regexp
          tramp-method-regexp
          tramp-postfix-method-format-alist tramp-build-postfix-method-format
          tramp-postfix-method-format tramp-build-postfix-method-regexp
          tramp-postfix-method-regexp
          tramp-user-regexp tramp-prefix-domain-regexp tramp-domain-regexp
          tramp-user-with-domain-regexp tramp-postfix-user-format
          tramp-postfix-user-regexp tramp-host-regexp
          tramp-prefix-ipv6-format-alist tramp-build-prefix-ipv6-format
          tramp-prefix-ipv6-format tramp-build-prefix-ipv6-regexp
          tramp-prefix-ipv6-regexp tramp-ipv6-regexp
          tramp-postfix-ipv6-format-alist tramp-build-postfix-ipv6-format
          tramp-postfix-ipv6-format tramp-build-postfix-ipv6-regexp
          tramp-postfix-ipv6-regexp tramp-prefix-port-regexp tramp-port-regexp
          tramp-build-host-with-port-regexp tramp-host-with-port-regexp
          tramp-postfix-hop-format tramp-postfix-hop-regexp
          tramp-postfix-host-format-alist tramp-build-postfix-host-format
          tramp-postfix-host-format tramp-build-postfix-host-regexp
          tramp-postfix-host-regexp tramp-localname-regexp
          tramp-unknown-id-string tramp-unknown-id-integer
          tramp-root-id-string tramp-root-id-integer
          tramp-build-remote-file-name-spec-regexp
          tramp-remote-file-name-spec-regexp tramp-build-file-name-structure
          tramp-file-name-structure tramp-build-file-name-regexp
          tramp-initial-file-name-regexp tramp-file-name-regexp
          *tramp-ignored-file-name-regexp* tramp-volume-letter-regexp
          tramp-completion-method-regexp-alist
          tramp-build-completion-method-regexp tramp-completion-method-regexp
          tramp-build-completion-file-name-regexp
          tramp-completion-file-name-regexp tramp-autoload-file-name-regexp
          *tramp-chunksize* *tramp-process-connection-type*
          *tramp-connection-timeout* *tramp-connection-min-time-diff*
          *tramp-remote-path* *tramp-remote-process-environment*
          *tramp-propagate-emacsclient-tramp* *tramp-histfile-override*
          tramp-password-save-function *tramp-password-prompt-not-unique*
          *tramp-dont-suspend-timers* tramp-allow-double-percent
          tramp-completion-file-name-handler-alist
          tramp-foreign-file-name-handler-alist
          tramp-file-name-method tramp-file-name-user tramp-file-name-domain
          tramp-file-name-host tramp-file-name-port tramp-file-name-localname
          tramp-file-name-hop make-tramp-file-name tramp-file-name-p
          tramp-null-hop copy-tramp-file-name tramp-file-name-unify
          tramp-file-name-equal-p tramp-file-name-user-domain
          tramp-file-name-host-port tramp-prefix-domain-format
          tramp-prefix-port-format tramp-current-connection
          set!tramp-current-connection *tramp-inhibit-progress-reporter*
          *tramp-file-name-unify-function* *tramp-dissect-file-name-function*
          *tramp-tramp-file-p-function* *tramp-get-default-directory-function*
          *tramp-file-name-equal-p-function*
          *tramp-get-connection-buffer-function* *tramp-get-buffer-string-function*
          tramp-register-file-name-handlers
          *tramp-register-file-name-handlers-function*
          *tramp-cleanup-all-buffers-function*
          tramp--with-startup-hooks tramp--with-startup
          set!tramp-methods
          tramp-multi-hop-p-hook tramp-multi-hop-p tramp-add-hops
          tramp-compute-multi-hops tramp-extra-expand-args
          tramp-expand-args
          tramp-tainted-remote-process-buffers
          tramp-taint-remote-process-buffer
          tramp-delete-tainted-remote-process-buffer-function
          tramp-post-process-creation
          tramp-direct-async-process tramp-direct-async-process-p
          tramp-handle-make-symbolic-link
          tramp-handle-memory-info tramp-handle-process-attributes
          tramp-file-name-port-or-default
          tramp-get-connection-local-criteria
          tramp-get-method-parameter
          tramp-file-name-unquote-localname
          tramp-tramp-file-p tramp-file-local-name
          tramp-unquote-file-local-name
          tramp-find-method tramp-find-user tramp-find-host
          tramp-dissect-file-name tramp-ensure-dissected-file-name
          tramp-dissect-hop-name tramp-string-empty-or-nil-p
          tramp-buffer-name tramp-make-tramp-file-name
          tramp-make-tramp-hop-name
          tramp-completion-make-tramp-file-name
          tramp-get-buffer tramp-get-connection-buffer
          tramp-get-connection-name tramp-get-unique-process-name
          tramp-get-process tramp-get-connection-process
          tramp-set-connection-local-variables
          tramp-set-connection-local-variables-for-buffer
          tramp-get-default-directory tramp-get-buffer-string
          tramp-drop-volume-letter tramp-format-spec
          tramp-barf-if-file-missing tramp-signal-hook-function
          with-parsed-tramp-file-name
          tramp-progress-reporter-update with-tramp-progress-reporter
          with-tramp-timeout with-tramp-suspended-timers
          tramp-dns-sd-service-regexp
          tramp-set-completion-function tramp-get-completion-function
          tramp-inodes tramp-devices
          tramp-default-file-modes tramp-replace-environment-variables
          tramp-find-file-name-coding-system-alist
          tramp-register-operation-function!
          tramp-register-backend-file-name-handler-alist!
          tramp-run-real-handler
          tramp-file-name-for-operation-external
          tramp-file-name-for-operation
          tramp-find-foreign-file-name-handler
          tramp-add-external-operation tramp-external-operation-p
          tramp-remove-external-operation
          tramp-file-name-handler tramp-completion-file-name-handler
          tramp-autoload-file-name-handler
          tramp-register-autoload-file-name-handlers
          tramp-use-absolute-autoload-file-names
          tramp-unload-file-name-handlers
          tramp-register-foreign-file-name-handler
          tramp-exists-file-name-handler
          tramp-command-completion-p tramp-active-command-completion-p
          tramp-connectable-p
          tramp-completion-handle-expand-file-name
          tramp-completion-handle-file-directory-p
          tramp-completion-handle-file-exists-p
          *tramp-fnac-add-trailing-slash*
          tramp-skeleton-file-name-all-completions
          *tramp--last-hop-directory*
          tramp-completion-handle-file-name-all-completions
          tramp-completion-handle-file-name-completion
          tramp-completion-dissect-file-name
          tramp-completion-dissect-file-name1
          tramp-get-completion-methods tramp-get-completion-user-host
          tramp-completion-handle-file-name-directory
          tramp-completion-handle-file-name-nondirectory
          tramp-parse-default-user-host
          *tramp-completion-multi-hop-methods*
          *tramp-completion-use-auth-sources*
          tramp-parse-auth-sources tramp-parse-group tramp-parse-file
          tramp-parse-rhosts tramp-parse-rhosts-group
          tramp-parse-shosts tramp-parse-shosts-group
          tramp-parse-sconfig tramp-parse-sconfig-group
          tramp-parse-shostkeys-sknownhosts tramp-parse-shostkeys
          tramp-parse-sknownhosts tramp-parse-hosts
          tramp-parse-hosts-group tramp-parse-passwd
          tramp-parse-passwd-group tramp-parse-etc-group
          tramp-parse-etc-group-group tramp-parse-netrc
          tramp-parse-putty tramp-parse-putty-group
          tramp-register-completion-function!
          inhibit-remote-files without-remote-files
          *tramp-cleanup-connection-function*
          *tramp-cleanup-all-connections-function*
          *tramp-list-remote-buffers-function*
          *tramp-tolerate-tilde* *tramp-sh-file-name-handler-p-function*
          tramp-sh-file-name-handler-p
          *tramp-get-remote-path-function* tramp-get-remote-path
          *tramp-get-remote-pipe-buf-function* tramp-get-remote-pipe-buf
          *tramp-ssh-or-plink-options-function* tramp-ssh-or-plink-options
          *tramp-adb-file-name-p-function* tramp-adb-file-name-p
          *tramp-adb-get-device-function* tramp-adb-get-device
          tramp-skeleton-copy-directory
          tramp-skeleton-delete-directory tramp-skeleton-delete-file
          tramp-skeleton-directory-files
          tramp-skeleton-directory-files-and-attributes
          tramp-skeleton-expand-file-name
          *tramp-use-file-attributes* tramp-use-file-attributes
          tramp-skeleton-file-exists-p
          tramp-skeleton-file-local-copy tramp-skeleton-file-truename
          tramp-skeleton-make-directory tramp-skeleton-make-process
          tramp-skeleton-make-symbolic-link tramp-skeleton-process-file
          *tramp-inhibit-errors-if-setting-file-attributes-fail*
          tramp-skeleton-set-file-modes-times-uid-gid
          tramp-skeleton-write-region
          tramp-handle-file-local-copy-hook
          tramp-handle-write-region-hook
          tramp-handle-abbreviate-file-name
          tramp-handle-file-user-uid tramp-handle-file-group-gid
          tramp-handle-access-file tramp-handle-add-name-to-file
          tramp-handle-copy-directory tramp-handle-directory-file-name
          tramp-handle-directory-files
          tramp-handle-directory-files-and-attributes
          tramp-handle-dired-uncache tramp-handle-expand-file-name
          tramp-handle-file-accessible-directory-p
          tramp-handle-file-directory-p tramp-handle-file-equal-p
          tramp-handle-file-exists-p tramp-handle-file-in-directory-p
          tramp-handle-file-local-copy tramp-handle-file-modes
          tramp-handle-file-name-as-directory
          tramp-handle-file-name-case-insensitive-p
          tramp-handle-file-name-completion
          tramp-handle-file-name-directory
          tramp-handle-file-name-nondirectory
          tramp-handle-file-newer-than-file-p
          tramp-handle-file-readable-p tramp-handle-file-regular-p
          tramp-handle-file-remote-p tramp-handle-file-selinux-context
          tramp-handle-file-symlink-p tramp-handle-file-truename
          tramp-handle-file-writable-p
          tramp-equal-remote tramp-mode-string-to-int
          tramp-check-cached-permissions tramp-get-home-directory
          tramp-get-remote-uid tramp-get-remote-gid
          tramp-get-remote-groups
          *tramp-allow-unsafe-temporary-files* *tramp-send-command-function*
          *tramp-send-command-and-check-function*
          tramp-send-command-and-check
          tramp-interrupt-process tramp-signal-process
          tramp-handle-find-backup-file-name
          tramp-handle-insert-directory
          tramp-handle-insert-file-contents tramp-local-host-p
          tramp-ps-time tramp-process-attributes-ps-args
          tramp-process-attributes-ps-format tramp-get-process-attributes
          tramp-handle-list-system-processes
          tramp-get-lock-file tramp-get-lock-pid tramp-lock-file-info-regexp
          tramp-handle-file-locked-p tramp-handle-lock-file
          tramp-handle-make-lock-file-name tramp-handle-unlock-file
          tramp-handle-shell-command tramp-handle-start-file-process
          tramp-handle-substitute-in-file-name
          tramp-time-dont-know tramp-time-doesnt-exist tramp-defined-time
          tramp-handle-set-visited-file-modtime
          tramp-handle-verify-visited-file-modtime tramp-time-diff
          tramp-stat-marker tramp-stat-quoted-marker tramp-gio-events
          tramp-handle-file-notify-add-watch
          tramp-handle-file-notify-valid-p
          tramp-file-notify-process-sentinel tramp-directory-watched
          tramp-handle-file-notify-rm-watch
          *tramp-process-action-regexp* *tramp-use-fingerprint*
          tramp-action-ignore-message tramp-action-login
          tramp-action-password tramp-action-otp-password
          tramp-action-fingerprint tramp-action-succeed
          tramp-action-permission-denied tramp-action-yesno
          tramp-action-yn tramp-action-terminal
          tramp-action-show-message tramp-action-confirm-message
          tramp-action-show-and-confirm-message
          tramp-action-process-alive tramp-action-out-of-band
          tramp-register-action-function!
          tramp-process-one-action tramp-process-actions
          with-tramp-locked-connection tramp-accept-process-output
          tramp-search-regexp tramp-check-for-regexp tramp-wait-for-regexp
          tramp-send-string tramp-process-sentinel
          tramp-get-inode tramp-get-device
          tramp-read-passwd tramp-read-passwd-without-cache
          tramp-clear-passwd
          tramp-get-remote-tmpdir tramp-make-tramp-temp-name
          tramp-make-tramp-temp-file tramp-shell-quote-argument
          tramp-unquote-shell-quote-argument
          tramp-file-mode-type-map tramp-file-mode-permissions
          tramp-file-mode-from-int tramp-set-file-uid-gid
          tramp-get-local-uid tramp-get-local-gid tramp-get-local-locale
          tramp-convert-file-attributes tramp-read-id-output
          tramp-delete-temp-file-function tramp-subst-strs-in-string
          tramp-handle-temporary-file-directory
          tramp-handle-make-nearby-temp-file
          tramp-initial-end-of-output with-tramp-local-environment
          tramp-start-process tramp-call-process
          tramp-call-process-region tramp-process-lines
          tramp-process-running-p tramp-get-remote-null-device
          tramp-local-environment-variable-p
          tramp-handle-make-process
          tramp-handle-make-auto-save-file-name)

  (begin

    ;;------------------------------------------------------------------
    ;; Startup scheduling (`tramp--with-startup')
    ;;------------------------------------------------------------------

    (define tramp--with-startup-hooks '())
    (define tramp--startup-done #f)
    ;; ^ Forms to be executed at the end of tramp.el.  Emacs adds a
    ;;   closure to `tramp--startup-hook'; this library runs the list
    ;;   at the bottom of the file.

    (define (tramp--with-startup thunk)
      "Schedule THUNK to be executed at the end of tramp.el."
      (if tramp--startup-done
          (thunk)
          (set! tramp--with-startup-hooks
                (cons thunk tramp--with-startup-hooks))))

    (define (set!tramp-methods value)
      "Set `tramp-methods' across libraries."
      (set! tramp-methods value)
      value)

    ;;------------------------------------------------------------------
    ;; User Customizable Internal Variables
    ;;------------------------------------------------------------------

    (defgroup tramp ()
      "Edit remote files with a combination of ssh, scp, etc."
      :group 'files
      :group 'comm
      :version "22.1"
      :link '(info-link :tag "Tramp manual" "(tramp) Top"))

    (define *tramp-mode* (make-parameter #t))
    ;; ^ `tramp.el:137' - `(fboundp 'make-process)' is t here.

    (define-custom *tramp-backup-directory-alist* '()
      "Alist of filename patterns and backup directory names.
Each element looks like (REGEXP . DIRECTORY), with the same meaning like
in `backup-directory-alist'.  If a Tramp file is backed up, and DIRECTORY
is a local file name, the backup directory is prepended with Tramp file
name prefix \\(method, user, host) of file.

  (setq tramp-backup-directory-alist backup-directory-alist)

gives the same backup policy for Tramp files on their hosts like the
policy for local files."
      :type '(repeat (cons (regexp :tag "Regexp matching filename")
                           (directory :tag "Backup directory name")))
      :link '(tramp-info-link :tag "Tramp manual" tramp-backup-directory-alist))

    (define-custom *tramp-auto-save-directory* #f
      "Put auto-save files in this directory, if set.
The idea is to use a local directory so that auto-saving is faster.
This setting has precedence over `auto-save-file-name-transforms'."
      :type '(choice (const :tag "Use default" nil)
                     (directory :tag "Auto save directory name"))
      :link '(tramp-info-link :tag "Tramp manual" tramp-auto-save-directory))

    (define-custom *tramp-encoding-shell*
      (if (eq? system-type 'android) "/system/bin/sh" "/bin/sh")
      "Use this program for encoding and decoding commands on the local host.
This shell is used to execute the encoding and decoding command on the
local host, so if you want to use \"~\" in those commands, you should
choose a shell here which groks tilde expansion.  \"/bin/sh\" normally
does not understand tilde expansion.

For encoding and decoding, commands like the following are executed:

    /bin/sh -c COMMAND < INPUT > OUTPUT

This variable can be used to change the \"/bin/sh\" part.  See the
variable `tramp-encoding-command-switch' for the \"-c\" part.

If the shell must be forced to be interactive, see
`tramp-encoding-command-interactive'.

Note that this variable is not used for remote commands.  There are
mechanisms in Tramp which automatically determine the right shell to use
for the remote host."
      :type '(file :must-match t)
      :link '(info-link :tag "Tramp manual" "(tramp) Remote shell setup"))

    (define-custom *tramp-encoding-command-switch* "-c"
      "Use this switch together with `tramp-encoding-shell' for local commands.
See the variable `tramp-encoding-shell' for more information."
      :type 'string
      :link '(info-link :tag "Tramp manual" "(tramp) Remote shell setup"))

    (define-custom *tramp-encoding-command-interactive* "-i"
      "Use this switch together with `tramp-encoding-shell' for interactive shells.
See the variable `tramp-encoding-shell' for more information."
      :version "24.1"
      :type '(choice (const nil) string)
      :link '(info-link :tag "Tramp manual" "(tramp) Remote shell setup"))

    (define tramp-system-name (or (system-name) ""))
    ;; ^ `tramp.el:220'.

    (define tramp-methods '())
    ;; ^ `tramp.el:224', "Alist of methods for remote files."  Its long
    ;;   docstring lives in Emacs's tramp.el; the method entries are
    ;;   populated by the method files.

    (define-custom *tramp-default-method*
      (cond ((and (eq? system-type 'windows-nt) (executable-find "pscp"))
             "pscp")
            ((executable-find "scp") "scp")
            (else "ftp"))
      "Default method to use for transferring files.
See `tramp-methods' for possibilities.
Also see `tramp-default-method-alist'."
      :type 'string
      :link '(info-link :tag "Tramp manual" "(tramp) Default Method"))

    (define-custom *tramp-default-method-alist* '()
      "Default method to use for specific host/user pairs.
This is an alist of items (HOST USER METHOD).  The first matching item
specifies the method to use for a file name which does not specify a
method.  HOST and USER are regular expressions or nil, which is
interpreted as a regular expression which always matches.  If no entry
matches, the variable `tramp-default-method' takes effect.

If the file name does not specify the user, lookup is done using the
empty string for the user name.

See `tramp-methods' for a list of possibilities for METHOD."
      :type '(repeat (list (choice :tag "Host regexp" regexp sexp)
                           (choice :tag "User regexp" regexp sexp)
                           (choice :tag "Method name" string (const nil))))
      :link '(info-link :tag "Tramp manual" "(tramp) Default Method"))

    (define tramp-default-method-marker "-")
    ;; ^ `tramp.el:473'.
    (set! tramp-methods
          (cons (list tramp-default-method-marker) tramp-methods))

    (define-custom *tramp-default-user* #f
      "Default user to use for transferring files.
It is nil by default; otherwise settings in configuration files like
\"~/.ssh/config\" would be overwritten.  Also see `tramp-default-user-alist'."
      :type '(choice (const nil) string)
      :link '(info-link :tag "Tramp manual" "(tramp) Default User"))

    (define-custom *tramp-default-user-alist* '()
      "Default user to use for specific method/host pairs.
This is an alist of items (METHOD HOST USER).  The first matching item
specifies the user to use for a file name which does not specify a
user.  METHOD and HOST are regular expressions or nil, which is
interpreted as a regular expression which always matches.  If no entry
matches, the variable `tramp-default-user' takes effect.

If the file name does not specify the method, lookup is done using the
empty string for the method name."
      :type '(repeat (list (choice :tag "Method regexp" regexp sexp)
                           (choice :tag "  Host regexp" regexp sexp)
                           (choice :tag "    User name" string (const nil))))
      :link '(info-link :tag "Tramp manual" "(tramp) Default User"))

    (define-custom *tramp-default-host* tramp-system-name
      "Default host to use for transferring files.
Useful for su and sudo methods mostly."
      :type 'string
      :link '(info-link :tag "Tramp manual" "(tramp) Default Host"))

    (define-custom *tramp-default-host-alist* '()
      "Default host to use for specific method/user pairs.
This is an alist of items (METHOD USER HOST).  The first matching item
specifies the host to use for a file name which does not specify a
host.  METHOD and USER are regular expressions or nil, which is
interpreted as a regular expression which always matches.  If no entry
matches, the variable `tramp-default-host' takes effect.

If the file name does not specify the method, lookup is done using the
empty string for the method name."
      :version "24.4"
      :type '(repeat (list (choice :tag "Method regexp" regexp sexp)
                           (choice :tag "  User regexp" regexp sexp)
                           (choice :tag "    Host name" string (const nil))))
      :link '(info-link :tag "Tramp manual" "(tramp) Default Host"))

    (define-custom *tramp-default-proxies-alist* '()
      "Route to be followed for specific host/user pairs.
This is an alist of items (HOST USER PROXY).  The first matching
item specifies the proxy to be passed for a file name located on
a remote target matching USER@HOST.  HOST and USER are regular
expressions, which could also cover a domain (USER%DOMAIN) or
port (HOST#PORT).  PROXY must be a Tramp filename without a
localname part.  Method and user name on PROXY are optional,
which is interpreted with the default values.

PROXY can contain the patterns %h and %u, which are replaced by
the strings matching HOST or USER (without DOMAIN and PORT parts),
respectively.

If an entry is added while parsing ad-hoc hop definitions, PROXY
carries the non-nil text property `tramp-ad-hoc'.

HOST, USER or PROXY could also be Lisp forms, which will be
evaluated.  The result must be a string or nil, which is
interpreted as a regular expression which always matches."
      :type '(repeat (list (choice :tag "Host regexp" regexp sexp)
                           (choice :tag "User regexp" regexp sexp)
                           (choice :tag " Proxy name" string (const nil))))
      :link '(info-link :tag "Tramp manual" "(tramp) Multi-hops"))

    (define-custom *tramp-save-ad-hoc-proxies* #f
      "Whether to save ad-hoc proxies persistently."
      :version "24.3"
      :type 'boolean
      :link '(info-link :tag "Tramp manual" "(tramp) Ad-hoc multi-hops"))

    (define-custom *tramp-show-ad-hoc-proxies* #f
      "Whether to show ad-hoc proxies in file names."
      :version "29.2"
      :type 'boolean
      :link '(info-link :tag "Tramp manual" "(tramp) Ad-hoc multi-hops"))

    (define-custom *tramp-restricted-shell-hosts-alist* '()
      "List of hosts, which run a restricted shell.
This is a list of regular expressions, which denote hosts running
a restricted shell like \"rbash\".  Those hosts can be used as
proxies only, see `tramp-default-proxies-alist'.  If the local
host runs a restricted shell, it shall be added to this list, too."
      :version "27.1"
      :type '(repeat (regexp :tag "Host regexp"))
      :link '(info-link :tag "Tramp manual" "(tramp) Multi-hops"))

    (define tramp-local-host-names
      (list tramp-system-name "localhost" "127.0.0.1" "::1"
            "localhost4" "localhost6"
            "ip6-localhost" "ip6-loopback"
            "ipv6-localhost" "ipv6-loopback"))
    ;; ^ `tramp.el:588'.

    (define-custom *tramp-local-host-regexp*
      (rx-to-string `(: bos (| . ,tramp-local-host-names) eos))
      "Regexp of host names which are regarded as local host.
If the local host runs a chrooted environment, set this to nil."
      :version "30.1"
      :type '(choice (const :tag "Chrooted environment" nil)
                     (regexp :tag "Host regexp"))
      :link '(tramp-info-link :tag "Tramp manual" tramp-local-host-regexp))

    (define tramp-completion-function-alist '())
    ;; ^ `tramp.el:608'.  Populated by the method files.

    (define tramp-echo-mark-marker "_echo")
    (define tramp-echo-mark-marker-length (%length tramp-echo-mark-marker))
    (define tramp-echo-mark
      (concat tramp-echo-mark-marker
              (make-string tramp-echo-mark-marker-length
                           (integer->char 8))))
    (define tramp-echoed-echo-mark-regexp
      (rx-to-string
       `(: ,tramp-echo-mark-marker
           (= ,tramp-echo-mark-marker-length "\b"
              (? " \b")))))
    ;; ^ `tramp.el:629-651'.  `?\b' is character 8.

    (define-custom *tramp-local-end-of-line* "\n"
      "String used for end of line in local processes."
      :version "24.1"
      :type 'string)

    (define-custom *tramp-rsh-end-of-line* "\n"
      "String used for end of line in rsh connections.
I don't think this ever needs to be changed, so please tell me about it
if you need to change this."
      :type 'string)

    (define-custom *tramp-keyboard-interactive-authentication-prompt-regexp*
      (rx "-- Keyboard-interactive authentication prompts "
          "from server: ------------------" (* blank) (* (any "\r\n")))
      "Regexp matching keyboard-interactive authentication requests.
The regexp should match at end of buffer."
      :version "31.1"
      :type 'regexp)

    (define-custom *tramp-login-prompt-regexp*
      (rx (* nonl) (| "user" "login") (? blank (* nonl)) ":" (* blank))
      "Regexp matching login-like prompts.
The regexp should match at end of buffer.

Sometimes the prompt is reported to look like \"login as:\"."
      :type 'regexp)

    (define-custom *tramp-shell-prompt-pattern*
      (rx (| bol "\r")
          (* (not (any "\n#$%>]")))
          (? "#") (any "#$%>]") (* blank))
      "Regexp to match prompts from remote shell.
Normally, Tramp expects you to configure `shell-prompt-pattern'
correctly, but sometimes it happens that you are connecting to a
remote host which sends a different kind of shell prompt.  Therefore,
Tramp recognizes things matched by `shell-prompt-pattern' as prompt,
and also things matched by this variable.  The default value of this
variable is similar to the default value of `shell-prompt-pattern',
which should work well in many cases.

This regexp must match both `tramp-initial-end-of-output' and
`tramp-end-of-output'."
      :type 'regexp
      :link '(tramp-info-link :tag "Tramp manual" tramp-shell-prompt-pattern))

    (define-custom *tramp-password-prompt-regexp*
      (rx-to-string
       `(: bol (* nonl)
           (group (| . ,(*password-word-equivalents*)))
           (* nonl) (any . ,(map char->integer (*password-colon-equivalents*)))
           (? ,(string (integer->char 0))) (* blank)))
      "Regexp matching password-like prompts.
The regexp should match at end of buffer.

This variable is, by default, initialized from
`password-word-equivalents' when Tramp is loaded, and it is
usually more convenient to add new passphrases to that variable
instead of altering this variable.

The `sudo' program appears to insert a `^@' character into the prompt."
      :version "29.1"
      :type 'regexp
      :link '(tramp-info-link :tag "Tramp manual" tramp-password-prompt-regexp))

    (define-custom *tramp-otp-password-prompt-regexp*
      (rx-to-string
       `(: bol (* nonl)
           (group (|
                   "Verification code"
                   "TACC Token Code"))
           (* nonl) (any . ,(map char->integer (*password-colon-equivalents*))) (* blank)))
      "Regexp matching one-time password prompts.
The regexp should match at end of buffer."
      :version "30.2"
      :type 'regexp
      :link '(tramp-info-link :tag "Tramp manual" tramp-otp-password-prompt-regexp))

    (define-custom *tramp-wrong-passwd-regexp*
      (rx bol (* nonl)
          (| "Permission denied"
             "Timeout, server not responding."
             "Sorry, try again."
             "Name or service not known"
             "Host key verification failed."
             "Authentication failed"
             "No supported authentication methods left to try!"
             (: "Login " (| "Incorrect" "incorrect"))
             (: "Connection " (| "refused" "closed"))
             (: "Received signal " (+ digit))
             "Verification timed out"
             "Failed to match fingerprint"
             "An unknown error occurred")
          (* nonl))
      "Regexp matching a `login failed' message.
The regexp should match at end of buffer."
      :type 'regexp
      :link '(tramp-info-link :tag "Tramp manual" tramp-wrong-passwd-regexp))

    (define-custom *tramp-fingerprint-prompt-regexp*
      (rx (| "Place your finger on"
             "Swipe your finger across"
             "Place your left thumb on"
             "Swipe your left thumb across"
             "Place your left index finger on"
             "Swipe your left index finger across"
             "Place your left middle finger on"
             "Swipe your left middle finger across"
             "Place your left ring finger on"
             "Swipe your left ring finger across"
             "Place your left little finger on"
             "Swipe your left little finger across"
             "Place your right thumb on"
             "Swipe your right thumb across"
             "Place your right index finger on"
             "Swipe your right index finger across"
             "Place your right middle finger on"
             "Swipe your right middle finger across"
             "Place your right ring finger on"
             "Swipe your right ring finger across"
             "Place your right little finger on"
             "Swipe your right little finger across"
             "Place your finger on the reader again"
             "Swipe your finger again"
             "Swipe was too short, try again"
             "Your finger was not centered, try swiping your finger again"
             "Remove your finger, and try swiping your finger again")
          (* nonl) (* (any "\r\n")))
      "Regexp matching fingerprint prompts.
The regexp should match at end of buffer."
      :version "30.2"
      :type 'regexp)

    (define-custom *tramp-yesno-prompt-regexp*
      (rx "Are you sure you want to continue connecting (yes/no"
          (? "/[fingerprint]") ")?"
          (* blank))
      "Regular expression matching all yes/no queries which need to be confirmed.
The confirmation should be done with \"yes\" or \"no\".
The regexp should match at end of buffer.
See also `tramp-yn-prompt-regexp'."
      :type 'regexp)

    (define-custom *tramp-yn-prompt-regexp*
      (rx (| (: "Store key in cache? (y/n" (* nonl) ")")
             "Update cached key? (y/n, Return cancels connection)"
             (: "Error: no such container \"" (+ nonl) "\"\n"
                "Create it now, out of image " (+ nonl) "? [Y/n]:"))
          (* blank))
      "Regular expression matching all y/n queries which need to be confirmed.
The confirmation should be done with \"y\" or \"n\".
The regexp should match at end of buffer.
See also `tramp-yesno-prompt-regexp'."
      :version "31.1"
      :type 'regexp)

    (define-custom *tramp-terminal-type* "dumb"
      "Value of TERM environment variable for logging in to remote host.
Because Tramp wants to parse the output of the remote shell, it is easily
confused by ANSI control escape sequences and suchlike.  Often, shell init
files conditionalize this setup based on the TERM environment variable."
      :group 'tramp
      :type 'string
      :link '(tramp-info-link :tag "Tramp manual" tramp-terminal-type))

    (define-custom *tramp-terminal-prompt-regexp*
      (rx (| (: "TERM = (" (* nonl) ")")
             (: "Terminal type? [" (* nonl) "]"))
          (* blank))
      "Regular expression matching all terminal setting prompts.
The regexp should match at end of buffer.
The answer will be provided by `tramp-action-terminal', which see."
      :type 'regexp)

    (define-custom *tramp-antispoof-regexp*
      (rx "Access granted. Press Return to begin session. ")
      "Regular expression matching plink's anti-spoofing message.
The regexp should match at end of buffer."
      :version "27.1"
      :type 'regexp)

    (define-custom *tramp-security-key-confirm-regexp*
      (rx bol (* "\r") "Confirm user presence for key " (* nonl) (* (any "\r\n")))
      "Regular expression matching security key confirmation message.
The regexp should match at end of buffer."
      :version "28.1"
      :type 'regexp)

    (define-custom *tramp-security-key-confirmed-regexp*
      (rx bol (* "\r") "User presence confirmed" (* (any "\r\n")))
      "Regular expression matching security key confirmation message.
The regexp should match at end of buffer."
      :version "28.1"
      :type 'regexp)

    (define-custom *tramp-security-key-timeout-regexp*
      (rx bol (* "\r") "sign_and_send_pubkey: signing failed for "
          (* nonl) (* (any "\r\n")))
      "Regular expression matching security key timeout message.
The regexp should match at end of buffer."
      :version "28.1"
      :type 'regexp)

    (define-custom *tramp-security-key-pin-regexp*
      (rx bol (* "\r") (group "Enter PIN for " (* nonl)) (* (any "\r\n")))
      "Regular expression matching security key PIN prompt.
The regexp should match at end of buffer."
      :version "29.3"
      :type 'regexp)

    (define-custom *tramp-operation-not-permitted-regexp*
      (rx (| (: "preserving times" (* nonl)) "set mode") ":" (* blank)
          "Operation not permitted")
      "Regular expression matching keep-date problems in (s)cp operations.
Copying has been performed successfully already, so this message can
be ignored safely."
      :type 'regexp)

    (define-custom *tramp-copy-failed-regexp*
      (rx (+ nonl) ": "
          (| "No such file or directory"
             "Permission denied"
             "is a directory"
             "not a regular file")
          (* blank))
      "Regular expression matching copy problems in (s)cp operations."
      :type 'regexp)

    (define-custom *tramp-process-alive-regexp* ""
      "Regular expression indicating a process has finished.
In fact this expression is empty by intention, it will be used only to
check regularly the status of the associated process.
The answer will be provided by `tramp-action-process-alive',
`tramp-action-out-of-band', which see."
      :type 'regexp)

    ;; `tramp-temp-name-prefix' (`tramp.el:913') is defined in
    ;; `tramp-compat' and imported/re-exported above.

    (define tramp-temp-buffer-name " *tramp temp*")

    (define (tramp-temp-buffer-file-name)
      "File name of a persistent local temporary file.
Useful for \"rsync\" like methods."
      (buffer-local-value (current-buffer) 'tramp-temp-buffer-file-name #f))
    (define (set!tramp-temp-buffer-file-name value)
      (set-buffer-local-value! (current-buffer)
                               'tramp-temp-buffer-file-name value))
    (put 'tramp-temp-buffer-file-name 'permanent-local #t)

    ;;------------------------------------------------------------------
    ;; File name syntax
    ;;------------------------------------------------------------------

    (define (tramp-set-syntax symbol value)
      "Set SYMBOL to value VALUE.
Used in user option `tramp-syntax'.  There are further variables
to be set, depending on VALUE."
      (unless (memq value (tramp-syntax-values))
        (tramp-user-error #f "Wrong `tramp-syntax' ~a" value))
      (unless (eq? (*tramp-syntax*) value)
        ((*tramp-cleanup-all-buffers-function*)))
      (*tramp-syntax* value)
      (set! tramp-prefix-format (tramp-build-prefix-format))
      (set! tramp-prefix-regexp (tramp-build-prefix-regexp))
      (set! tramp-method-regexp (tramp-build-method-regexp))
      (set! tramp-postfix-method-format
            (tramp-build-postfix-method-format))
      (set! tramp-postfix-method-regexp
            (tramp-build-postfix-method-regexp))
      (set! tramp-prefix-ipv6-format (tramp-build-prefix-ipv6-format))
      (set! tramp-prefix-ipv6-regexp (tramp-build-prefix-ipv6-regexp))
      (set! tramp-postfix-ipv6-format (tramp-build-postfix-ipv6-format))
      (set! tramp-postfix-ipv6-regexp (tramp-build-postfix-ipv6-regexp))
      (set! tramp-postfix-host-format (tramp-build-postfix-host-format))
      (set! tramp-postfix-host-regexp (tramp-build-postfix-host-regexp))
      (set! tramp-host-with-port-regexp (tramp-build-host-with-port-regexp))
      (set! tramp-remote-file-name-spec-regexp
            (tramp-build-remote-file-name-spec-regexp))
      (set! tramp-file-name-structure (tramp-build-file-name-structure))
      (set! tramp-file-name-regexp (tramp-build-file-name-regexp))
      (set! tramp-completion-method-regexp
            (tramp-build-completion-method-regexp))
      (set! tramp-completion-file-name-regexp
            (tramp-build-completion-file-name-regexp))
      ((*tramp-register-file-name-handlers-function*)))

    (define-custom *tramp-syntax* 'default
      "Tramp filename syntax to be used.

It can have the following values:

  `default'    -- Default syntax
  `simplified' -- Ange-FTP like syntax
  `separate'   -- Syntax as defined for XEmacs originally

Do not change the value by `setq', it must be changed only via
Customize.  See also `tramp-change-syntax'."
      :version "26.1"
      :package-version '(Tramp . "2.3.3")
      :type '(choice (const :tag "Default" default)
                     (const :tag "Ange-FTP" simplified)
                     (const :tag "XEmacs" separate))
      :require 'tramp
      :initialize custom-initialize-default
      :set tramp-set-syntax
      :link '(info-link :tag "Tramp manual" "(tramp) Change file name syntax"))

    (define *tramp-cleanup-all-buffers-function*
      (make-parameter (lambda () #f)))
    ;; ^ `tramp-cmds.el`'s; seam until that library is ported.

    (define *tramp-register-file-name-handlers-function*
      (make-parameter (lambda () #f)))
    ;; ^ `tramp-register-file-name-handlers' is defined later in
    ;;   tramp.el; seam until that section is ported.

    (define (tramp-register-file-name-handlers . rest)
      "Register Tramp's file name handlers (placeholder)."
      (apply (*tramp-register-file-name-handlers-function*) rest))

    (tramp--with-startup
     (lambda () (tramp-set-syntax '*tramp-syntax* (*tramp-syntax*))))

    (define (tramp-syntax-values)
      "Return possible values of `tramp-syntax', a list."
      (let ((values (cdr (get '*tramp-syntax* 'custom-type))))
        (set! values (mapcar last values))
        (set! values (mapcar car values))
        values))

    (define (tramp-lookup-syntax alist)
      "Look up a syntax string in ALIST according to `tramp-syntax'.
Raise an error if it is invalid."
      (or (cdr (%assq (*tramp-syntax*) alist))
          (error "Wrong `tramp-syntax' ~a" (*tramp-syntax*))))

    (define tramp-prefix-format-alist
      '((default . "/")
        (simplified . "/")
        (separate . "/[")))

    (define (tramp-build-prefix-format)
      "Return `tramp-prefix-format' according to `tramp-syntax'."
      (tramp-lookup-syntax tramp-prefix-format-alist))

    (define tramp-prefix-format #f)

    (define (tramp-build-prefix-regexp)
      "Return `tramp-prefix-regexp'."
      (rx bos (literal (tramp-build-prefix-format))))

    (define tramp-prefix-regexp #f)

    (define tramp-method-regexp-alist
      `((default . ,(rx (| (literal tramp-default-method-marker) (>= 2 alnum))))
        (simplified . "")
        (separate
         . ,(rx (? (| (literal tramp-default-method-marker) (>= 2 alnum)))))))

    (define (tramp-build-method-regexp)
      "Return `tramp-method-regexp' according to `tramp-syntax'."
      (tramp-lookup-syntax tramp-method-regexp-alist))

    (define tramp-method-regexp #f)

    (define tramp-postfix-method-format-alist
      '((default . ":")
        (simplified . "")
        (separate . "/")))

    (define (tramp-build-postfix-method-format)
      "Return `tramp-postfix-method-format' according to `tramp-syntax'."
      (tramp-lookup-syntax tramp-postfix-method-format-alist))

    (define tramp-postfix-method-format #f)

    (define (tramp-build-postfix-method-regexp)
      "Return `tramp-postfix-method-regexp'."
      (rx (literal (tramp-build-postfix-method-format))))

    (define tramp-postfix-method-regexp #f)

    (define tramp-user-regexp
      (rx (| (+ (not (any "/\\^$!#&?*:;,|[]{}()<>`'\"" blank control)))
             (: "$" (+ (any "_" alnum))))))

    (define tramp-prefix-domain-regexp
      (rx (literal tramp-prefix-domain-format)))

    (define tramp-domain-regexp (rx (+ (any "._-" alnum))))

    (define tramp-user-with-domain-regexp
      (rx (group (regexp tramp-user-regexp))
          (regexp tramp-prefix-domain-regexp)
          (group (regexp tramp-domain-regexp))))

    (define tramp-postfix-user-format "@")

    (define tramp-postfix-user-regexp
      (rx (literal tramp-postfix-user-format)))

    (define tramp-host-regexp (rx (+ (any "%._-" alnum))))

    (define tramp-prefix-ipv6-format-alist
      '((default . "[")
        (simplified . "[")
        (separate . "")))

    (define (tramp-build-prefix-ipv6-format)
      "Return `tramp-prefix-ipv6-format' according to `tramp-syntax'."
      (tramp-lookup-syntax tramp-prefix-ipv6-format-alist))

    (define tramp-prefix-ipv6-format #f)

    (define (tramp-build-prefix-ipv6-regexp)
      "Return `tramp-prefix-ipv6-regexp'."
      (rx (literal tramp-prefix-ipv6-format)))

    (define tramp-prefix-ipv6-regexp #f)

    (define tramp-ipv6-regexp (rx (+ (* alnum) ":") (* (any "." alnum))))

    (define tramp-postfix-ipv6-format-alist
      '((default . "]")
        (simplified . "]")
        (separate . "")))

    (define (tramp-build-postfix-ipv6-format)
      "Return `tramp-postfix-ipv6-format' according to `tramp-syntax'."
      (tramp-lookup-syntax tramp-postfix-ipv6-format-alist))

    (define tramp-postfix-ipv6-format #f)

    (define (tramp-build-postfix-ipv6-regexp)
      "Return `tramp-postfix-ipv6-regexp'."
      (rx (literal tramp-postfix-ipv6-format)))

    (define tramp-postfix-ipv6-regexp #f)

    (define tramp-prefix-port-regexp
      (rx (literal tramp-prefix-port-format)))

    (define tramp-port-regexp (rx (+ digit)))

    (define (tramp-build-host-with-port-regexp)
      "Return `tramp-host-with-port-regexp'."
      (rx
       (group (| (regexp tramp-host-regexp)
                 (: (regexp tramp-prefix-ipv6-regexp)
                    (? (regexp tramp-ipv6-regexp))
                    (regexp tramp-postfix-ipv6-regexp))))
       (regexp tramp-prefix-port-regexp)
       (group (regexp tramp-port-regexp))))

    (define tramp-host-with-port-regexp #f)

    (define tramp-postfix-hop-format "|")

    (define tramp-postfix-hop-regexp
      (rx (literal tramp-postfix-hop-format)))

    (define tramp-postfix-host-format-alist
      '((default . ":")
        (simplified . ":")
        (separate . "]")))

    (define (tramp-build-postfix-host-format)
      "Return `tramp-postfix-host-format' according to `tramp-syntax'."
      (tramp-lookup-syntax tramp-postfix-host-format-alist))

    (define tramp-postfix-host-format #f)

    (define (tramp-build-postfix-host-regexp)
      "Return `tramp-postfix-host-regexp'."
      (rx (literal tramp-postfix-host-format)))

    (define tramp-postfix-host-regexp #f)

    (define tramp-localname-regexp (rx (* (not (any "\r\n"))) eos))

    (define tramp-unknown-id-string "UNKNOWN")
    (define tramp-unknown-id-integer -1)
    (define tramp-root-id-string "root")
    (define tramp-root-id-integer 0)

    ;;------------------------------------------------------------------
    ;; File name format
    ;;------------------------------------------------------------------

    (define (tramp-build-remote-file-name-spec-regexp)
      "Construct a regexp matching a Tramp file name for a Tramp syntax.
It is expected, that `tramp-syntax' has the proper value."
      (rx
       (group (regexp tramp-method-regexp)) (regexp tramp-postfix-method-regexp)
       (? (group (regexp tramp-user-regexp)) (regexp tramp-postfix-user-regexp))
       (? (group (| (regexp tramp-host-regexp)
                    (: (regexp tramp-prefix-ipv6-regexp)
                       (? (regexp tramp-ipv6-regexp))
                       (regexp tramp-postfix-ipv6-regexp)))
                 (? (regexp tramp-prefix-port-regexp)
                    (regexp tramp-port-regexp))))))

    (define tramp-remote-file-name-spec-regexp #f)

    (define (tramp-build-file-name-structure)
      "Construct the Tramp file name structure for a Tramp syntax.
It is expected, that `tramp-syntax' has the proper value.
See `tramp-file-name-structure'."
      (list
       (rx
        (regexp tramp-prefix-regexp)
        (? (group (+ (regexp tramp-remote-file-name-spec-regexp)
                     (regexp tramp-postfix-hop-regexp))))
        (regexp tramp-remote-file-name-spec-regexp)
        (regexp tramp-postfix-host-regexp)
        (group (regexp tramp-localname-regexp)))
       5 6 7 8 1))

    (define tramp-file-name-structure #f)

    (define (tramp-build-file-name-regexp)
      "Return `tramp-file-name-regexp'."
      (car tramp-file-name-structure))

    (define tramp-initial-file-name-regexp
      "\\`/[^/:]+:[^/:]*:")

    (define tramp-file-name-regexp tramp-initial-file-name-regexp)

    (define-custom *tramp-ignored-file-name-regexp* #f
      "Regular expression matching file names that are not under Tramp's control."
      :version "27.1"
      :type '(choice (const nil) regexp)
      :link '(tramp-info-link :tag "Tramp manual" tramp-ignored-file-name-regexp))

    (define tramp-volume-letter-regexp
      (if (eq? system-type 'windows-nt) (rx bos alpha ":") ""))

    (define tramp-completion-method-regexp-alist
      `((default . ,(rx (| (literal tramp-default-method-marker) (+ alnum))))
        (simplified . "")
        (separate . ,(rx (| (literal tramp-default-method-marker) (* alnum))))))

    (define (tramp-build-completion-method-regexp)
      "Return `tramp-completion-method-regexp' according to `tramp-syntax'."
      (tramp-lookup-syntax tramp-completion-method-regexp-alist))

    (define tramp-completion-method-regexp #f)

    (define (tramp-build-completion-file-name-regexp)
      "Return `tramp-completion-file-name-regexp' according to `tramp-syntax'."
      (if (eq? (*tramp-syntax*) 'separate)
          (rx bos "/" (? "[" (* (not "]")) eos))
          (rx
           (regexp tramp-prefix-regexp)
           (* (regexp tramp-remote-file-name-spec-regexp)
              (regexp tramp-postfix-hop-regexp))
           (? (regexp tramp-completion-method-regexp)
              (? (regexp tramp-postfix-method-regexp)
                 (? (regexp tramp-user-regexp)
                    (regexp tramp-postfix-user-regexp))
                 (? (| (regexp tramp-host-regexp)
                       (: (regexp tramp-prefix-ipv6-regexp)
                          (? (regexp tramp-ipv6-regexp)
                             (? (regexp tramp-postfix-ipv6-regexp))))))))
           eos)))

    (define tramp-completion-file-name-regexp #f)

    (define tramp-autoload-file-name-regexp
      "\\`/\\(?:-\\|[^/:|]\\{2,\\}\\):")

    (define-custom *tramp-chunksize* #f
      "If non-nil, chunksize for sending input to local process.
It is necessary only on systems which have a buggy `process-send-string'
implementation.  The necessity, whether this variable must be set, can be
checked via the code in GNU Emacs's tramp.el docstring."
      :type '(choice (const nil) integer)
      :link '(tramp-info-link :tag "Tramp manual" tramp-chunksize))

    (define-custom *tramp-process-connection-type* #t
      "Overrides `process-connection-type' for connections from Tramp.
Tramp binds `process-connection-type' to the value given here before
opening a connection to a remote host."
      :type '(choice (const nil) (const t) (const pipe) (const pty))
      :link '(tramp-info-link :tag "Tramp manual" tramp-process-connection-type))

    (define-custom *tramp-connection-timeout* 60
      "Defines the max time to wait for establishing a connection (in seconds).
This can be overwritten for different connection types in `tramp-methods'.

The timeout does not include the time reading a password."
      :version "24.4"
      :type 'integer)

    (define-custom *tramp-connection-min-time-diff* 5
      "Defines seconds between two consecutive connection attempts.
This is necessary as self defense mechanism, in order to avoid
yo-yo connection attempts when the remote host is unavailable.

A value of 0 or nil suppresses this check.  This might be
necessary, when several out-of-order copy operations are
performed, or when several asynchronous processes will be started
in a short time frame.  In those cases it is recommended to
let-bind this variable."
      :version "24.4"
      :type '(choice (const nil) integer))

    (define-custom *tramp-remote-path*
      '(tramp-default-remote-path "/bin" "/usr/bin" "/sbin" "/usr/sbin"
        "/usr/local/bin" "/usr/local/sbin" "/local/bin" "/local/freeware/bin"
        "/local/gnu/bin" "/usr/freeware/bin" "/usr/pkg/bin" "/usr/contrib/bin"
        "/opt/bin" "/opt/sbin" "/opt/local/bin"
        "/opt/homebrew/bin" "/opt/homebrew/sbin")
      "List of directories to search for executables on remote host.
For every remote host, this variable will be set buffer local,
keeping the list of existing directories on that host."
      :group 'tramp
      :type '(repeat (choice
                      (const :tag "Default Directories" tramp-default-remote-path)
                      (const :tag "Private Directories" tramp-own-remote-path)
                      (string :tag "Directory")))
      :link '(info-link :tag "Tramp manual" "(tramp) Remote programs"))

    (define-custom *tramp-remote-process-environment*
      '("ENV=''" "TMOUT=0" "LC_CTYPE=''"
        "CDPATH=" "HISTORY=" "MAIL=" "MAILCHECK=" "MAILPATH=" "PAGER=cat"
        "autocorrect=" "correct=")
      "List of environment variables to be set on the remote host.

Each element should be a string of the form ENVVARNAME=VALUE.  An
entry ENVVARNAME= disables the corresponding environment variable,
which might have been set in the init files like ~/.profile.

Special handling is applied to some environment variables,
which should not be set here:

The PATH environment variable should be set via `tramp-remote-path'.

The TERM environment variable should be set via `tramp-terminal-type'.

The EMACSCLIENT_TRAMP environment variable will be set accordingly, if
`tramp-propagate-emacsclient-tramp' is non-nil.

The INSIDE_EMACS environment variable will automatically be set
based on the Tramp and Emacs versions, and should not be set here."
      :version "26.1"
      :type '(repeat string)
      :link '(info-link :tag "Tramp manual" "(tramp) Remote processes"))

    (define-custom *tramp-propagate-emacsclient-tramp* #f
      "Whether to propagate the EMACSCLIENT_TRAMP environment variable."
      :version "31.1"
      :type 'boolean
      :link '(info-link :tag "Tramp manual" "(tramp) Remote processes"))

    (define-custom *tramp-histfile-override* "~/.tramp_history"
      "When invoking a shell, override the HISTFILE with this value.
When setting to a string, it redirects the shell history to that
file.  Be careful when setting to \"/dev/null\"; this might
result in undesired results when using \"bash\" as shell.

The value t unsets any setting of HISTFILE, and sets both
HISTFILESIZE and HISTSIZE to 0.  If you set this variable to nil,
however, the *override* is disabled, so the history will go to
the default storage location, e.g. \"$HOME/.sh_history\"."
      :group 'tramp
      :version "25.2"
      :type '(choice (const :tag "Do not override HISTFILE" #f)
                     (const :tag "Unset HISTFILE" #t)
                     (string :tag "Redirect to a file"))
      :link '(info-link :tag "Tramp manual" "(tramp) Managing remote shell history"))

    ;;------------------------------------------------------------------
    ;; Internal Variables
    ;;------------------------------------------------------------------

    (define tramp-password-save-function #f)
    (define *tramp-password-prompt-not-unique* (make-parameter #f))
    (define *tramp-dont-suspend-timers* (make-parameter #f))

    (define tramp-completion-file-name-handler-alist
      '((expand-file-name . tramp-completion-handle-expand-file-name)
        (file-directory-p . tramp-completion-handle-file-directory-p)
        (file-exists-p . tramp-completion-handle-file-exists-p)
        (file-name-all-completions
         . tramp-completion-handle-file-name-all-completions)
        (file-name-completion . tramp-completion-handle-file-name-completion)
        (file-name-directory . tramp-completion-handle-file-name-directory)
        (file-name-nondirectory . tramp-completion-handle-file-name-nondirectory)))

    (define tramp-foreign-file-name-handler-alist '())



    ;;------------------------------------------------------------------
    ;; Internal functions which must come first:
    ;; conversion between external representation and internal data
    ;; structure.
    ;;------------------------------------------------------------------

    ;; `tramp-multi-hop-p' and `tramp-add-hops' (`tramp.el:5323',
    ;; `:5330') live in the handler section at the end of this library,
    ;; as they do in `tramp.el'.  They used to be seam wrappers here
    ;; while the handler section was unported; Guile resolves the
    ;; forward references from the callers below.

    (define (%tramp-file-name-unify vec . rest)
      "Unify VEC by removing localname and hop from `tramp-file-name' structure.
IF VEC is nil, set it to `tramp-null-hop'.
If LOCALNAME is an absolute file name, set it as localname.
If LOCALNAME is a relative file name, return `tramp-cache-undefined'.
Objects returned by this function compare `equal' if they refer
to the same connection.  Make a copy in order to avoid side
effects."
      (let ((localname (if (pair? rest) (car rest) #f)))
        (if (and (string? localname)
                 (not (file-name-absolute-p localname)))
            tramp-cache-undefined
            (begin
              (unless vec (set! vec tramp-null-hop))
              (when (tramp-file-name-p vec)
                (set! vec (copy-tramp-file-name vec))
                (setf (tramp-file-name-localname vec)
                      (and (string? localname)
                           (file-name-unquote
                            (directory-file-name localname))))
                (setf (tramp-file-name-hop vec) #f))
              vec))))

    (*tramp-file-name-unify-function* %tramp-file-name-unify)

    (define (tramp-file-name-equal-p vec1 vec2)
      "Check, whether VEC1 and VEC2 denote the same `tramp-file-name'.
LOCALNAME and HOP do not count."
      (and (tramp-file-name-p vec1) (tramp-file-name-p vec2)
           (equal? (tramp-file-name-unify vec1)
                   (tramp-file-name-unify vec2))))

    (*tramp-file-name-equal-p-function* tramp-file-name-equal-p)

    (define (tramp-file-name-port-or-default vec)
      "Return port component of VEC.
If nil, return `tramp-default-port'."
      (or (tramp-file-name-port vec)
          (tramp-get-method-parameter vec 'tramp-default-port)))

    (define (tramp-get-connection-local-criteria vec)
      "Get connection-local criteria for VEC."
      (let ((method (tramp-file-name-method vec))
            (user-domain (tramp-file-name-user-domain vec))
            (host-port (tramp-file-name-host-port vec)))
        (append
         '(:application tramp)
         (if method
             (list ':protocol (substring-no-properties method))
             '())
         (if user-domain
             (list ':user (substring-no-properties user-domain))
             '())
         (if host-port
             (list ':machine (substring-no-properties host-port))
             '()))))

    (define (tramp-get-method-parameter vec param . default-arg)
      "Return the method parameter PARAM.
If VEC is a vector, check first in connection properties.
Afterwards, check in `tramp-methods'.  If the `tramp-methods'
entry does not exist, return DEFAULT."
      (let ((default (if (pair? default-arg) (car default-arg) #f))
            (hash-entry
             (replace-regexp-in-string
              (rx bos "tramp-") "" (symbol-name param))))
        (if (tramp-connection-property-p vec hash-entry)
            ;; We use the cached property.
            (tramp-get-connection-property vec hash-entry)
            ;; Use the static value from `tramp-methods'.
            (let ((methods-entry
                   (%assoc param
                           (%assoc (tramp-file-name-method vec)
                                   tramp-methods))))
              (if methods-entry
                  (cadr methods-entry)
                  ;; Return the default value.
                  default)))))

    (*tramp-get-method-parameter-function* tramp-get-method-parameter)

    (define (tramp-file-name-unquote-localname vec)
      "Return unquoted localname component of VEC."
      (file-name-unquote (tramp-file-name-localname vec)))

    (define (tramp-tramp-file-p name)
      "Return t if NAME is a string with Tramp file name syntax."
      (and (*tramp-mode*) (stringp name)
           ;; No "/:" and "/c:".  This is not covered by
           ;; `tramp-file-name-regexp'.
           (not (string-match-p (rx bos "/" (? alpha) ":") name))
           ;; Excluded file names.
           (or (null? (or (*tramp-ignored-file-name-regexp*) '()))
               (not (string-match-p (*tramp-ignored-file-name-regexp*) name)))
           (string-match-p tramp-file-name-regexp name)
           #t))

    (*tramp-tramp-file-p-function* tramp-tramp-file-p)

    (define (tramp-file-local-name name)
      "Return the local name component of NAME.
This function removes from NAME the specification of the remote host and
the method of accessing the host, leaving only the part that identifies
NAME locally on the remote system.  If NAME does not match
`tramp-file-name-regexp', just `file-local-name' is called.  The
returned file name can be used directly as argument of `make-process',
`process-file', `start-file-process', or `shell-command'."
      (or (and (tramp-tramp-file-p name)
               (string-match (nth 0 tramp-file-name-structure) name)
               (match-string (nth 4 tramp-file-name-structure) name))
          (file-local-name name)))

    (*tramp-file-local-name-function* tramp-file-local-name)

    (define (tramp-unquote-file-local-name name)
      "Return unquoted localname of NAME."
      (file-name-unquote (tramp-file-local-name name)))

    (define (tramp-find-method method user host)
      "Return the right method string to use depending on USER and HOST.
This is METHOD, if non-nil.  Otherwise, do a lookup in
`tramp-default-method-alist' and `tramp-default-method'."
      (when (and method
                 (or (string-empty-p method)
                     (string-equal method tramp-default-method-marker)))
        (set! method #f))
      (let ((result
             (or method
                 (let loop ((choices (*tramp-default-method-alist*)))
                   (if (not (pair? choices))
                       #f
                       (let ((item (car choices)))
                         (if (and (string-match-p (or (nth 0 item) "")
                                                  (or host ""))
                                  (string-match-p (or (nth 1 item) "")
                                                  (or user "")))
                             (nth 2 item)
                             (loop (cdr choices))))))
                 (*tramp-default-method*))))
        ;; We must mark, whether a default value has been used.
        (if (or method (null? (or result '())))
            result
            (propertize result 'tramp-default #t))))

    (define (tramp-find-user method user host)
      "Return the right user string to use depending on METHOD and HOST.
This is USER, if non-nil.  Otherwise, do a lookup in
`tramp-default-user-alist' and `tramp-default-user'."
      (let ((result
             (or user
                 (let loop ((choices (*tramp-default-user-alist*)))
                   (if (not (pair? choices))
                       #f
                       (let ((item (car choices)))
                         (if (and (string-match-p (or (nth 0 item) "")
                                                  (or method ""))
                                  (string-match-p (or (nth 1 item) "")
                                                  (or host "")))
                             (nth 2 item)
                             (loop (cdr choices))))))
                 (*tramp-default-user*))))
        ;; We must mark, whether a default value has been used.
        (if (or user (null? (or result '())))
            result
            (propertize result 'tramp-default #t))))

    (define (tramp-find-host method user host)
      "Return the right host string to use depending on METHOD and USER.
This is HOST, if non-nil.  Otherwise, do a lookup in
`tramp-default-host-alist' and `tramp-default-host'."
      (let ((result
             (or (and (length> host 0) host)
                 (let loop ((choices (*tramp-default-host-alist*)))
                   (if (not (pair? choices))
                       #f
                       (let ((item (car choices)))
                         (if (and (string-match-p (or (nth 0 item) "")
                                                  (or method ""))
                                  (string-match-p (or (nth 1 item) "")
                                                  (or user "")))
                             (nth 2 item)
                             (loop (cdr choices))))))
                 (*tramp-default-host*))))
        ;; We must mark, whether a default value has been used.
        (if (or (length> host 0) (null? (or result '())))
            result
            (propertize result 'tramp-default #t))))

    (define tramp-allow-double-percent #t)
    ;; ^ `tramp.el:1837': `(not (eq system-type 'windows-nt))' is t here.

    (define (tramp-dissect-file-name name . rest)
      "Return a `tramp-file-name' structure of NAME, a remote file name.
The structure consists of method, user, domain, host, port,
localname (file name on remote host), and hop.

Unless NODEFAULT is non-nil, method, user and host are expanded
to their default values.  For the other file name parts, no
default values are used."
      (let ((nodefault (if (pair? rest) (car rest) #f)))
        (save-match-data
          (unless (tramp-tramp-file-p name)
            (tramp-user-error #f "Not a Tramp file name: \"%s\"" name))
          (if (not (string-match (nth 0 tramp-file-name-structure) name))
              (error "`tramp-file-name-structure' didn't match!")
              (let ((method (match-string (nth 1 tramp-file-name-structure) name))
                    (user (match-string (nth 2 tramp-file-name-structure) name))
                    (host (match-string (nth 3 tramp-file-name-structure) name))
                    (localname (match-string (nth 4 tramp-file-name-structure) name))
                    (hop (match-string (nth 5 tramp-file-name-structure) name))
                    (domain #f) (port #f) (v #f))
                (when user
                  (while (string-match
                          (rx bos "$" (group (+ (any "_" alnum))) eos) user)
                    (set! user (or (getenv (match-string 1 user)) "")))
                  (when (string-match tramp-user-with-domain-regexp user)
                    (set! domain (match-string 2 user))
                    (set! user (match-string 1 user))))

                (when host
                  (when (string-match tramp-host-with-port-regexp host)
                    (set! port (match-string 2 host))
                    (set! host (match-string 1 host)))
                  (when (string-match tramp-prefix-ipv6-regexp host)
                    (set! host (replace-match "" #f #t host)))
                  (when (string-match tramp-postfix-ipv6-regexp host)
                    (set! host (replace-match "" #f #t host))))

                (unless nodefault
                  (when hop
                    (set! v (tramp-dissect-hop-name hop))
                    (set! hop (tramp-make-tramp-hop-name v)))
                  (let ((default-host
                         (or (and v
                                  (not (string-search "%h"
                                                      (tramp-file-name-host v)))
                                  (tramp-file-name-host v))
                             (*tramp-default-host*))))
                    (parameterize ((*tramp-default-host* default-host))
                      (set! method (tramp-find-method method user host))
                      (set! user (tramp-find-user method user host))
                      (set! host (tramp-find-host method user host))
                      (when hop
                        ;; Replace placeholders.
                        (set! hop
                              (tramp-format-spec
                               hop (format-spec-make #\h host #\u user)))))))

                ;; Return result.  Apply sanity checks.
                (set! v (make-tramp-file-name
                         ':method method ':user user ':domain domain
                         ':host host ':port port ':localname localname
                         ':hop hop))
                (unless (or nodefault (*non-essential*)
                            (%assoc method tramp-methods))
                  (tramp-user-error
                   v "Method `%s' is not known" method))
                ;; Only some methods from tramp-sh.el do support multi-hops.
                (unless (or (null? (or hop '())) nodefault (*non-essential*)
                            (tramp-multi-hop-p v))
                  (tramp-user-error
                   v "Method `%s' is not supported for multi-hops" method))
                (call-with-buffer-local
                 'connection-local-variables-alist '()
                 (lambda ()
                   (hack-connection-local-variables
                    (tramp-get-connection-local-criteria v))
                   (let ((allow-double-percent
                          (alist-get 'tramp-allow-double-percent
                                     (connection-local-variables-alist)
                                     tramp-allow-double-percent)))
                     ;; User name could be invalid after expansion of
                     ;; environment variables, or contain a literal
                     ;; environment variable.
                     (unless (tramp-string-empty-or-nil-p user)
                       (when (or (not (string-match-p tramp-user-regexp user))
                                 (string-match-p
                                  (rx "$") (tramp-file-name-user-domain v))
                                 (and (not allow-double-percent)
                                      (string-match-p
                                       (rx "%" (* nonl) "%")
                                       (tramp-file-name-user-domain v))))
                         (tramp-user-error
                          v "Not a valid user name: \"%s\""
                          (tramp-file-name-user-domain v))))
                     ;; Host name could contain a literal environment
                     ;; variable.
                     (unless (tramp-string-empty-or-nil-p host)
                       (when (or (not (string-match-p tramp-host-regexp host))
                                 (string-match-p (rx "$") host)
                                 (and (not allow-double-percent)
                                      (string-match-p (rx "%" (* nonl) "%") host)))
                         (tramp-user-error
                          v "Not a valid host name: \"%s\"" host))))))
                v)))))

    (*tramp-dissect-file-name-function* tramp-dissect-file-name)

    (define (tramp-ensure-dissected-file-name vec-or-filename)
      "Return a `tramp-file-name' structure for VEC-OR-FILENAME.

VEC-OR-FILENAME may be either a string or a `tramp-file-name'.
If it's not a Tramp filename, return nil."
      (cond
       ((tramp-file-name-p vec-or-filename) vec-or-filename)
       ((tramp-tramp-file-p vec-or-filename)
        (tramp-dissect-file-name vec-or-filename))))

    (define (tramp-dissect-hop-name name . rest)
      "Return a `tramp-file-name' structure of `hop' part of NAME.
See `tramp-dissect-file-name' for details."
      (let ((nodefault (if (pair? rest) (car rest) #f)))
        (let ((v (tramp-dissect-file-name
                  (concat tramp-prefix-format
                          (replace-regexp-in-string
                           (rx (regexp tramp-postfix-hop-regexp) eos)
                           tramp-postfix-host-format name))
                  nodefault)))
          ;; Only some methods from tramp-sh.el do support multi-hops.
          (unless (or nodefault (*non-essential*) (tramp-multi-hop-p v))
            (tramp-user-error
             v "Method `%s' is not supported for multi-hops"
             (tramp-file-name-method v)))
          ;; Return result.
          v)))

    (define (tramp-string-empty-or-nil-p string)
      "Check whether STRING is empty or nil."
      (or (not string) (string=? string "")))

    (define (tramp-buffer-name vec)
      "A name for the connection buffer VEC."
      (let ((method (tramp-file-name-method vec))
            (user-domain (tramp-file-name-user-domain vec))
            (host-port (tramp-file-name-host-port vec)))
        (if (tramp-string-empty-or-nil-p user-domain)
            (format "*tramp/%s %s*" method host-port)
            (format "*tramp/%s %s@%s*" method user-domain host-port))))

    (define (tramp-make-tramp-file-name vec . rest)
      "Construct a Tramp file name from VEC.
If LOCALNAME is nil, the value in VEC is used.  If it is a
symbol, a null localname will be used.  Otherwise, LOCALNAME is
expected to be a string, which will be used."
      (let ((localname-arg (if (pair? rest) (car rest) #f)))
        (let* ((method (tramp-file-name-method vec))
               (user (tramp-file-name-user vec))
               (domain (tramp-file-name-domain vec))
               (host (tramp-file-name-host vec))
               (port (tramp-file-name-port vec))
               (hop (tramp-file-name-hop vec))
               (localname
                (cond
                 ((not localname-arg) (tramp-file-name-localname vec))
                 ((string? localname-arg) localname-arg)
                 (else #f))))
          (when hop
            ;; Keep hop in file name for completion or when indicated.
            (unless (or (*minibuffer-completing-file-name*)
                        (*tramp-show-ad-hoc-proxies*))
              (set! hop #f))
            ;; Assure that the hops are in `tramp-default-proxies-alist'.
            (unless (*minibuffer-completing-file-name*)
              (tramp-add-hops vec)))

          ;; Unless `tramp-syntax' is `simplified', we need a method.
          (when (and (not (string-empty-p tramp-postfix-method-format))
                     (tramp-string-empty-or-nil-p method))
            (error "Wrong type argument: stringp, ~a" method))
          (concat tramp-prefix-format hop
                  (if (not (string-empty-p tramp-postfix-method-format))
                      (concat method tramp-postfix-method-format)
                      #f)
                  user
                  (if (not (tramp-string-empty-or-nil-p domain))
                      (concat tramp-prefix-domain-format domain)
                      #f)
                  (if (not (tramp-string-empty-or-nil-p user))
                      tramp-postfix-user-format
                      #f)
                  (if host
                      (if (string-match-p tramp-ipv6-regexp host)
                          (concat tramp-prefix-ipv6-format host
                                  tramp-postfix-ipv6-format)
                          host)
                      #f)
                  (if (not (tramp-string-empty-or-nil-p port))
                      (concat tramp-prefix-port-format port)
                      #f)
                  tramp-postfix-host-format
                  localname))))

    (*tramp-make-tramp-file-name-function* tramp-make-tramp-file-name)

    (define (tramp-make-tramp-hop-name vec)
      "Construct a Tramp hop name from VEC."
      (concat
       (tramp-file-name-hop vec)
       (thread-last
        (replace-regexp-in-string
         (rx (regexp tramp-postfix-host-regexp) eos) tramp-postfix-hop-format
         (tramp-make-tramp-file-name (tramp-file-name-unify vec)))
        (replace-regexp-in-string tramp-prefix-regexp ""))))

    (define (tramp-completion-make-tramp-file-name method user host localname)
      "Construct a Tramp file name from METHOD, USER, HOST and LOCALNAME.
It must not be a complete Tramp file name, but as long as there are
necessary only.  This function will be used in file name completion."
      (concat tramp-prefix-format
              (if (and (not (tramp-string-empty-or-nil-p method))
                       (not (string-empty-p tramp-postfix-method-format)))
                  (concat method tramp-postfix-method-format)
                  #f)
              (if (not (tramp-string-empty-or-nil-p user))
                  (concat user tramp-postfix-user-format)
                  #f)
              (if (not (tramp-string-empty-or-nil-p host))
                (concat
                 (cond
                  ((string-match
                    (rx (group (regexp tramp-ipv6-regexp))
                        (group (regexp tramp-prefix-port-regexp)
                               (regexp tramp-port-regexp)))
                    host)
                   (concat
                    tramp-prefix-ipv6-format (match-string 1 host)
                    tramp-postfix-ipv6-format (match-string 2 host)))
                  ((string-match-p tramp-ipv6-regexp host)
                   (concat
                    tramp-prefix-ipv6-format host tramp-postfix-ipv6-format))
                  (else host))
                 tramp-postfix-host-format)
                #f)
              localname))

    (define (tramp-get-buffer vec . rest)
      "Get the connection buffer to be used for VEC.
Unless DONT-CREATE, the buffer is created when it doesn't exist yet."
      (let ((dont-create (if (pair? rest) (car rest) #f)))
        (or (get-buffer (tramp-buffer-name vec))
            (unless dont-create
              (with-current-buffer (get-buffer-create (tramp-buffer-name vec))
                ;; We use the existence of connection property " connected"
                ;; as indication, whether a connection is active.  It keeps
                ;; the connection buffer, for cleanup.
                (tramp-set-connection-property
                 vec " connected"
                 (tramp-get-connection-property vec " process-buffer"))
                (buffer-disable-undo)
                (set!buffer-default-directory
                 (current-buffer) (tramp-make-tramp-file-name vec 'noloc))
                (current-buffer))))))

    (define (tramp-get-connection-buffer vec . rest)
      "Get the connection buffer to be used for VEC.
Unless DONT-CREATE, the buffer is created when it doesn't exist yet.
In case a second asynchronous communication has been started, it is different
from `tramp-get-buffer'."
      (let ((dont-create (if (pair? rest) (car rest) #f)))
        (or (tramp-get-connection-property vec " process-buffer")
            (tramp-get-buffer vec dont-create))))

    (*tramp-get-connection-buffer-function* tramp-get-connection-buffer)

    (define (tramp-get-connection-name vec)
      "Get the connection name to be used for VEC.
In case a second asynchronous communication has been started, it is different
from the default one."
      (or (tramp-get-connection-property vec " process-name")
          (tramp-buffer-name vec)))

    (define (tramp-get-unique-process-name name)
      "Return a unique process name, based on NAME."
      (let ((name1 name)
            (i 0))
        (while (get-process name1)
          (set! i (+ i 1))
          (set! name1 (format "%s<%d>" name i)))
        name1))

    (define (tramp-get-process vec-or-proc)
      "Get the default connection process to be used for VEC-OR-PROC.
Return `tramp-cache-undefined' in case it doesn't exist."
      (or (and (tramp-file-name-p vec-or-proc)
               (get-buffer-process (tramp-buffer-name vec-or-proc)))
          (and (processp vec-or-proc)
               (tramp-get-process (process-get vec-or-proc 'tramp-vector)))
          tramp-cache-undefined))

    (define (tramp-get-connection-process vec)
      "Get the connection process to be used for VEC.
In case a second asynchronous communication has been started, it is different
from the default one."
      (and (tramp-file-name-p vec) (get-process (tramp-get-connection-name vec))))

    (define (tramp-set-connection-local-variables vec)
      "Set connection-local variables in the connection buffer used for VEC."
      (with-current-buffer (tramp-get-connection-buffer vec)
        (hack-connection-local-variables-apply
         (tramp-get-connection-local-criteria vec))))

    (define (tramp-set-connection-local-variables-for-buffer)
      "Set connection-local variables in the current buffer."
      (when (tramp-tramp-file-p (default-directory))
        (hack-connection-local-variables-apply
         (connection-local-criteria-for-default-directory))))

    (define (tramp-get-default-directory buffer)
      "Return `default-directory' of BUFFER."
      (and (bufferp buffer)
           (buffer-local-value buffer 'default-directory)))

    (*tramp-get-default-directory-function* tramp-get-default-directory)

    (define (tramp-get-buffer-string . rest)
      "Return contents of BUFFER.
If BUFFER is not a buffer or a buffer name, return the contents
of `current-buffer'."
      (let ((buffer (if (pair? rest) (car rest) #f)))
        (with-current-buffer
            (if (or (bufferp buffer) (and (stringp buffer) (get-buffer buffer)))
                buffer (current-buffer))
          (substring-no-properties (buffer-string)))))

    (*tramp-get-buffer-string-function* tramp-get-buffer-string)


    ;;------------------------------------------------------------------
    ;; Progress, timeouts and the parsed-file-name macro
    ;;------------------------------------------------------------------

    (define-syntax tramp-barf-if-file-missing
      ;; GNU Emacs's `tramp-barf-if-file-missing' (`tramp.el:2185`): a
      ;; non-`file-missing' error is re-signalled with its original
      ;; condition symbol and data.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ vec filename body ...)
         (condition-case err
             (let ((signal-hook-function #f))
               body ...)
           (error
            (if (not (or (file-exists-p filename)
                         (file-symlink-p filename)))
                (when (tramp-connectable-p vec)
                  (tramp-error vec 'file-missing filename))
                (signal (car err) (cdr err))))))))

    (define (tramp-signal-hook-function error-symbol data)
      "Function to be called via `signal-hook-function'."
      (unless (eq? error-symbol 'void-variable)
        (parameterize ((*inhibit-message* #t))
          (tramp-error
           (let ((conn (*tramp-current-connection*)))
             (and (pair? conn) (car conn)))
           error-symbol
           (mapconcat (lambda (x) (format "%s" x)) data " ")))))

    (define-syntax with-parsed-tramp-file-name
      ;; GNU Emacs's `with-parsed-tramp-file-name' (`tramp.el:2216').
      ;; The component names are made with `datum->syntax' at the call
      ;; site so the body's identifiers see them; the accessors stay in
      ;; this library.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (define (elements s)
          (syntax-case s ()
            ((a . d) (cons (syntax a) (elements (syntax d))))
            (_ '())))
        (syntax-case stx ()
          ((_ filename var body ...)
           (let* ((fn-id (syntax filename))
                  (var-id (syntax var))
                  (var-datum (syntax->datum var-id))
                  (prefix (and (symbol? var-datum) var-datum))
                  (ctx (if prefix var-id stx))
                  (v-id (if prefix var-id (datum->syntax ctx 'v)))
                  (field-ids
                   (map (lambda (field)
                          (if prefix
                              (datum->syntax
                               ctx
                               (string->symbol
                                (string-append (symbol->string prefix) "-"
                                               (symbol->string field))))
                              (datum->syntax ctx field)))
                        '(method user domain host port localname hop)))
                  (bodies (elements (syntax (body ...)))))
             #`(let* ((#,v-id (tramp-dissect-file-name #,fn-id))
                      (#,(list-ref field-ids 0)
                       (tramp-file-name-method #,v-id))
                      (#,(list-ref field-ids 1)
                       (tramp-file-name-user #,v-id))
                      (#,(list-ref field-ids 2)
                       (tramp-file-name-domain #,v-id))
                      (#,(list-ref field-ids 3)
                       (tramp-file-name-host #,v-id))
                      (#,(list-ref field-ids 4)
                       (tramp-file-name-port #,v-id))
                      (#,(list-ref field-ids 5)
                       (tramp-file-name-localname #,v-id))
                      (#,(list-ref field-ids 6)
                       (tramp-file-name-hop #,v-id)))
                 #,@bodies))))))

    (define (tramp-progress-reporter-update reporter . rest)
      "Report progress of an operation for Tramp."
      (let* ((value (if (pair? rest) (car rest) #f))
             (update-text (if (and (pair? rest) (pair? (cdr rest)))
                              (cadr rest)
                              #f))
             (parameters (cdr reporter))
             (message (vector-ref parameters 3)))
        (when (string-search message (or (current-message) ""))
          (progress-reporter-update reporter value update-text))))

    (define (%with-tramp-progress-reporter vec level message thunk)
      (if (or noninteractive (*inhibit-message*))
          (thunk)
          (begin
            (tramp-message vec level "%s..." message)
            (let* ((cookie "failed")
                   (pr (and (not (*tramp-inhibit-progress-reporter*))
                            (<= level (min (*tramp-verbose*) 3))
                            (make-progress-reporter message)))
                   (tm (and pr (run-at-time 3 0.1
                                            tramp-progress-reporter-update
                                            pr))))
              (let ((value
                     (dynamic-wind
                      (lambda () #f)
                      (lambda ()
                        (let ((v (parameterize
                                     ((*tramp-inhibit-progress-reporter*
                                       (or (*tramp-inhibit-progress-reporter*)
                                           tm)))
                                   (thunk))))
                          (set! cookie "done")
                          v))
                      (lambda ()
                        (when (and tm pr)
                          (cancel-timer tm)
                          (parameterize ((*inhibit-message* #t)
                                         (*message-log-max* #f))
                            (progress-reporter-done pr)))))))
                (tramp-message vec level "%s...%s" message cookie)
                value)))))

    (define-syntax with-tramp-progress-reporter
      ;; Execute BODY, spinning a progress reporter with MESSAGE.
      (syntax-rules ()
        ((_ vec level message body ...)
         (%with-tramp-progress-reporter vec level message
                                        (lambda () body ...)))))

    (define-syntax with-tramp-timeout
      ;; GNU Emacs's `with-tramp-timeout' (`tramp.el:2288').  `timeout'
      ;; in the condition is the caller's variable of that name, as it is
      ;; in Emacs's unhygienic macro; hence the `datum->syntax' with the
      ;; use-site context.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ (seconds timeout ...) body ...)
           (let ((timeout-id (datum->syntax stx 'timeout)))
             (with-syntax ((timeout-id timeout-id)
                           ((timeout-forms ...) (let loop ((s (syntax (timeout ...))) (acc '()))
                                                  (syntax-case s ()
                                                    ((a . d) (loop (syntax d) (cons (syntax a) acc)))
                                                    (_ (reverse acc)))))
                           ((body-forms ...) (let loop ((s (syntax (body ...))) (acc '()))
                                               (syntax-case s ()
                                                 ((a . d) (loop (syntax d) (cons (syntax a) acc)))
                                                 (_ (reverse acc))))))
               #'(if (and (natnump seconds) (not (zerop timeout-id)))
                     (with-timeout (seconds timeout-forms ...) body-forms ...)
                     (begin body-forms ...))))))))

    (define-syntax with-tramp-suspended-timers
      ;; Run BODY with suspended timers. Obey `*tramp-dont-suspend-timers*'.
      (syntax-rules ()
        ((_ body ...)
         (if (*tramp-dont-suspend-timers*)
             (begin body ...)
             (let ((stimers (with-timeout-suspend)))
               (parameterize ((*timer-list* '()) (*timer-idle-list* '()))
                 (dynamic-wind
                  (lambda () #f)
                  (lambda () body ...)
                  (lambda () (with-timeout-unsuspend stimers)))))))))

    (define (tramp-drop-volume-letter name)
      "Cut off unnecessary drive letter from file NAME."
      (save-match-data
        (let ((quoted (file-name-quoted-p name 'top))
              (result (file-name-unquote name 'top)))
          (set! result
                (replace-regexp-in-string
                 (rx (regexp tramp-volume-letter-regexp) "/") "/" result))
          (if quoted (file-name-quote result 'top) result))))

    (define (tramp-format-spec format specification)
      "Implement `format-spec' in Tramp.
FORMAT could contain \"%\" which is not intended as format character,
for example in USER%DOMAIN or POD%NAMESPACE."
      (format-spec
       (replace-regexp-in-string (rx "%" (group (= 2 alnum))) "%%\\1" format)
       specification))


    ;;------------------------------------------------------------------
    ;; Config Manipulation Functions
    ;;------------------------------------------------------------------

    (define tramp-dns-sd-service-regexp
      (rx bol "_" (+ (any "-" alnum)) "._tcp" eol))
    ;; ^ GNU Emacs's `tramp-dns-sd-service-regexp' (`tramp.el:2349').


    (define (tramp-set-completion-function method function-list)
      "Set the list of completion functions for METHOD."
      (define (entry-valid? entry)
        (let ((fn (nth 0 entry))
              (file (nth 1 entry)))
          (and (or (procedure? fn) (symbol? fn))
               (stringp file)
               (cond
                ((string-prefix-p "HKEY_CURRENT_USER" file)
                 (and (memq system-type '(cygwin windows-nt))
                      (zerop (tramp-call-process
                              #f "reg" #f #f #f "query" file))))
                ((string-match-p tramp-dns-sd-service-regexp file) #t)
                ((string-equal method file) #t)
                (else (file-exists-p file))))))
      (set! tramp-completion-function-alist
            (let loop ((rest tramp-completion-function-alist) (acc '()))
              (cond ((not (pair? rest)) (reverse acc))
                    ((equal? (caar rest) method) (loop (cdr rest) acc))
                    (else (loop (cdr rest) (cons (car rest) acc))))))
      (let ((r (let loop ((v function-list) (seen '()) (kept '()))
                 (if (not (pair? v))
                     (reverse kept)
                     (let ((entry (car v)))
                       (if (member entry seen)
                           (loop (cdr v) seen kept)
                           (loop (cdr v) (cons entry seen)
                                 (if (entry-valid? entry)
                                     (cons entry kept)
                                     kept))))))))
        (when (pair? r)
          (set! tramp-completion-function-alist
                (cons (cons method r) tramp-completion-function-alist))))
      #f)

    (define (tramp-get-completion-function method)
      "Return a list of completion functions for METHOD."
      (append
       (list
        (list 'tramp-parse-default-user-host method)
        (list 'tramp-parse-auth-sources method)
        (list 'tramp-parse-connection-properties method))
       (let ((cell (assoc method tramp-completion-function-alist)))
         (if cell (cdr cell) '()))))

    (define tramp-inodes 0)
    ;; ^ GNU Emacs's `tramp-inodes' (`tramp.el:2400').

    (define tramp-devices 0)
    ;; ^ GNU Emacs's `tramp-devices' (`tramp.el:2409').

    (define (tramp-default-file-modes filename . rest)
      "Return file modes of FILENAME as integer."
      (let ((flag (if (pair? rest) (car rest) #f)))
        (or (file-modes filename flag)
            (logand (default-file-modes) #o0666))))

    (define (tramp-replace-environment-variables filename)
      "Replace environment variables in FILENAME.
Return the string with the replaced variables."
      (substitute-env-vars filename 'only-defined))

    (define (tramp-find-file-name-coding-system-alist filename tmpname)
      "Like `find-operation-coding-system' for Tramp filenames."
      (let loop ((elt-list (*file-coding-system-alist*)) (result '()))
        (if (not (pair? elt-list))
            (nreverse result)
            (let ((elt (car elt-list)))
              (if (and (pair? elt)
                       (stringp (car elt))
                       (string-match-p (car elt) filename))
                  (loop (cdr elt-list)
                        (cons (cons (regexp-quote tmpname) (cdr elt))
                              result))
                  (loop (cdr elt-list) result))))))

    ;;------------------------------------------------------------------
    ;; File name operations and the real handler
    ;;------------------------------------------------------------------

    (define tramp--operation-functions (make-hash-table ':test eq?))
    ;; ^ The tree's stand-in for Emacs's function obarray in this file:
    ;;   Emacs's backends name their handler functions with symbols and
    ;;   rely on `symbol-function'/`funcall' to resolve them.  Every
    ;;   symbol used as a handler (real file primitive, completion
    ;;   handler, backend handler) is registered here as a procedure.

    (define (tramp-register-operation-function! name function)
      "Register FUNCTION as the implementation of file operation NAME."
      (hashq-set! tramp--operation-functions name function)
      function)

    (define (%tramp-operation-function operation)
      (or (hashq-ref tramp--operation-functions operation)
          (error "Unknown file I/O primitive: ~a" operation)))

    (define *tramp-send-command-function*
      (make-parameter
       (lambda (vec command)
         (error "tramp-send-command is not ported yet"))))
    ;; ^ `tramp-send-command` is `tramp-sh.el`'s; `insert-file-contents`
    ;;   uses it for a remote partial read.  The seam signals until the
    ;;   backend is ported.

    (define *tramp-send-command-and-check-function*
      (make-parameter
       (lambda (vec command)
         (error "tramp-send-command-and-check is not ported yet"))))
    (define (tramp-send-command-and-check vec command)
      "Execute COMMAND on the remote host VEC and return its status."
      ((*tramp-send-command-and-check-function*) vec command))

    (define *tramp-cleanup-connection-function*
      (make-parameter (lambda (vec . rest) #f)))
    ;; ^ `tramp-cleanup-connection' is `tramp-cmds.el`'s; the default is
    ;;   a no-op until that library lands.

    (define *tramp-cleanup-all-connections-function* (make-parameter #f))
    ;; ^ `tramp-cleanup-all-connections', likewise.

    (tramp-register-operation-function! 'expand-file-name expand-file-name)
    (tramp-register-operation-function! 'abbreviate-file-name abbreviate-file-name)
    (tramp-register-operation-function! 'add-name-to-file add-name-to-file)
    (tramp-register-operation-function! 'copy-directory copy-directory)
    (tramp-register-operation-function! 'copy-file copy-file)
    (tramp-register-operation-function! 'delete-directory delete-directory)
    (tramp-register-operation-function! 'delete-file delete-file)
    (tramp-register-operation-function! 'directory-files directory-files)
    (tramp-register-operation-function! 'directory-files-and-attributes
                                        directory-files-and-attributes)
    (tramp-register-operation-function! 'directory-file-name
                                        directory-file-name)
    (tramp-register-operation-function! 'file-accessible-directory-p
                                        file-accessible-directory-p)
    (tramp-register-operation-function! 'file-attributes file-attributes)
    (tramp-register-operation-function! 'file-directory-p file-directory-p)
    (tramp-register-operation-function! 'file-equal-p file-equal-p)
    (tramp-register-operation-function! 'file-exists-p file-exists-p)
    (tramp-register-operation-function! 'file-executable-p file-executable-p)
    (tramp-register-operation-function! 'file-group-gid file-group-gid)
    (tramp-register-operation-function! 'file-in-directory-p
                                        file-in-directory-p)
    (tramp-register-operation-function! 'file-local-copy file-local-copy)
    (tramp-register-operation-function! 'file-modes file-modes)
    (tramp-register-operation-function! 'file-name-all-completions
                                        file-name-all-completions)
    (tramp-register-operation-function! 'file-name-as-directory
                                        file-name-as-directory)
    (tramp-register-operation-function! 'file-name-case-insensitive-p
                                        file-name-case-insensitive-p)
    (tramp-register-operation-function! 'file-name-completion
                                        file-name-completion)
    (tramp-register-operation-function! 'file-name-directory
                                        file-name-directory)
    (tramp-register-operation-function! 'file-name-nondirectory
                                        file-name-nondirectory)
    (tramp-register-operation-function! 'file-name-sans-versions
                                        file-name-sans-versions)
    (tramp-register-operation-function! 'file-newer-than-file-p
                                        file-newer-than-file-p)
    (tramp-register-operation-function! 'file-readable-p file-readable-p)
    (tramp-register-operation-function! 'file-regular-p file-regular-p)
    (tramp-register-operation-function! 'file-relative-name
                                        file-relative-name)
    (tramp-register-operation-function! 'file-remote-p file-remote-p)
    (tramp-register-operation-function! 'file-symlink-p file-symlink-p)
    (tramp-register-operation-function! 'file-system-info file-system-info)
    (tramp-register-operation-function! 'file-truename file-truename)
    (tramp-register-operation-function! 'file-user-uid file-user-uid)
    (tramp-register-operation-function! 'file-writable-p file-writable-p)
    (tramp-register-operation-function! 'find-backup-file-name
                                        find-backup-file-name)
    (tramp-register-operation-function! 'get-file-buffer get-file-buffer)
    (tramp-register-operation-function! 'lock-file lock-file)
    (tramp-register-operation-function! 'unlock-file unlock-file)
    (tramp-register-operation-function! 'file-locked-p file-locked-p)
    (tramp-register-operation-function! 'make-lock-file-name
                                        make-lock-file-name)
    (tramp-register-operation-function! 'file-acl file-acl)
    (tramp-register-operation-function! 'set-file-acl set-file-acl)
    (tramp-register-operation-function! 'file-selinux-context
                                        file-selinux-context)
    (tramp-register-operation-function! 'set-file-selinux-context
                                        set-file-selinux-context)
    (tramp-register-operation-function! 'insert-directory insert-directory)
    (tramp-register-operation-function! 'insert-file-contents
                                        insert-file-contents)
    (tramp-register-operation-function! 'list-system-processes
                                        list-system-processes)
    (tramp-register-operation-function! 'make-directory make-directory)
    (tramp-register-operation-function! 'make-nearby-temp-file
                                        make-nearby-temp-file)
    (tramp-register-operation-function! 'make-auto-save-file-name
                                        make-auto-save-file-name)
    (tramp-register-operation-function! 'make-process make-process)
    (tramp-register-operation-function! 'make-symbolic-link
                                        make-symbolic-link)
    (tramp-register-operation-function! 'process-attributes
                                        process-attributes)
    (tramp-register-operation-function! 'process-file process-file)
    (tramp-register-operation-function! 'rename-file rename-file)
    (tramp-register-operation-function! 'set-file-modes set-file-modes)
    (tramp-register-operation-function! 'set-file-times set-file-times)
    (tramp-register-operation-function! 'set-visited-file-modtime
                                        set-visited-file-modtime)
    (tramp-register-operation-function! 'start-file-process
                                        start-file-process)
    (tramp-register-operation-function! 'substitute-in-file-name
                                        substitute-in-file-name)
    (tramp-register-operation-function! 'temporary-file-directory
                                        temporary-file-directory)
    (tramp-register-operation-function! 'verify-visited-file-modtime
                                        verify-visited-file-modtime)
    (tramp-register-operation-function! 'write-region write-region)

    (define (tramp-run-real-handler operation args)
      "Invoke normal file name handler for OPERATION.
First arg specifies the OPERATION, second arg ARGS is a list of
arguments to pass to the OPERATION."
      (let* ((inhibit-handlers
              (append
               (list tramp-file-name-handler
                     tramp-completion-file-name-handler
                     tramp-autoload-file-name-handler
                     'tramp-vc-file-name-handler
                     'tramp-crypt-file-name-handler
                     'cygwin-mount-name-hook-function
                     'cygwin-mount-map-drive-hook-function)
               (if (eq? (*inhibit-file-name-operation*) operation)
                   (or (*inhibit-file-name-handlers*) '())
                   '())))
             (inhibit-operation operation)
             (args (if (and (pair? args) (tramp-file-name-p (car args)))
                       (cons #f (cdr args))
                       args)))
        (parameterize ((*inhibit-file-name-handlers* inhibit-handlers)
                       (*inhibit-file-name-operation* inhibit-operation))
          (apply (%tramp-operation-function operation) args))))

    (define tramp-file-name-for-operation-external '())
    ;; ^ GNU Emacs's `tramp-file-name-for-operation-external'
    ;;   (`tramp.el:2459').

    (define (tramp-file-name-for-operation operation . args)
      "Return file name related to OPERATION file primitive.
ARGS are the arguments OPERATION has been called with.

It does not always return a Tramp file name, for example if the
first argument of `expand-file-name' is absolute and not remote.
Must be handled by the callers."
      (let ((external-type (let ((cell (%assq operation
                                                tramp-file-name-for-operation-external)))
                             (and cell (cdr cell)))))
        (cond
         ;; FILE resp DIRECTORY.
         ((or (memq operation
                    '(abbreviate-file-name access-file byte-compiler-base-file-name
                      delete-directory delete-file diff-latest-backup-file
                      directory-file-name directory-files
                      directory-files-and-attributes dired-uncache file-acl
                      file-accessible-directory-p file-attributes
                      file-directory-p file-executable-p file-exists-p
                      file-local-copy file-locked-p file-modes
                      file-name-as-directory file-name-case-insensitive-p
                      file-name-directory file-name-nondirectory
                      file-name-sans-versions file-notify-add-watch
                      file-ownership-preserved-p file-readable-p file-regular-p
                      file-remote-p file-selinux-context file-symlink-p
                      file-system-info file-truename file-writable-p
                      find-backup-file-name get-file-buffer
                      insert-directory insert-file-contents load lock-file
                      make-directory make-lock-file-name set-file-acl
                      set-file-modes set-file-selinux-context set-file-times
                      substitute-in-file-name unhandled-file-name-directory
                      unlock-file vc-registered
                      tramp-set-file-uid-gid))
              (eq? external-type 'file))
          (if (and (pair? args) (stringp (nth 0 args))
                   (file-name-absolute-p (nth 0 args)))
              (nth 0 args)
              (default-directory)))

         ;; STRING FILE.
         ((eq? operation 'make-symbolic-link) (nth 1 args))

         ;; FILE DIRECTORY resp FILE1 FILE2.
         ((memq operation
                '(add-name-to-file copy-directory copy-file
                  file-equal-p file-in-directory-p
                  file-name-all-completions file-name-completion
                  file-newer-than-file-p rename-file))
          (cond
           ((tramp-tramp-file-p (nth 0 args)) (nth 0 args))
           ((and (pair? (cdr args)) (stringp (nth 1 args))
                 (file-name-absolute-p (nth 1 args)))
            (nth 1 args))
           (else (default-directory))))

         ;; FILE DIRECTORY resp FILE1 FILE2.
         ((eq? operation 'expand-file-name)
          (cond
           ((and (pair? args) (stringp (nth 0 args))
                 (file-name-absolute-p (nth 0 args)))
            (nth 0 args))
           ((tramp-tramp-file-p (if (pair? (cdr args)) (nth 1 args) #f))
            (nth 1 args))
           (else (default-directory))))

         ;; START END FILE.
         ((eq? operation 'write-region)
          (if (and (pair? (cddr args)) (stringp (nth 2 args))
                   (file-name-absolute-p (nth 2 args)))
              (nth 2 args)
            (default-directory)))

         ;; BUFFER.
         ((memq operation
                '(make-auto-save-file-name
                  set-visited-file-modtime verify-visited-file-modtime))
          (buffer-file-name
           (if (and (pair? args) (bufferp (nth 0 args)))
               (nth 0 args)
               (current-buffer))))

         ;; COMMAND.
         ((or (memq operation
                    '(exec-path list-system-processes make-nearby-temp-file
                      make-process memory-info process-attributes process-file
                      shell-command start-file-process temporary-file-directory
                      file-group-gid file-user-uid))
              (eq? external-type 'default-directory))
          (default-directory))

         ;; PROC or BUFFER.
         ((or (memq operation '(file-notify-rm-watch file-notify-valid-p))
              (eq? external-type 'process))
          (let ((vec (and (pair? args) (processp (nth 0 args))
                          (process-get (nth 0 args) 'tramp-vector))))
            (or (and vec (tramp-make-tramp-file-name vec))
                (let ((buf
                       (let ((arg (and (pair? args) (nth 0 args))))
                         (cond
                          ((processp arg) (process-buffer arg))
                          ((bufferp arg) (get-buffer arg))
                          ((stringp arg)
                           ;; Process or buffer name.
                           (or (let ((proc (get-process arg)))
                                 (and proc (process-buffer proc)))
                               (get-buffer arg)))
                          (else #f)))))
                  (and buf (tramp-get-default-directory buf)))
                "")))

         ;; VEC.
         ((or (memq operation
                    '(tramp-get-home-directory tramp-get-remote-gid
                      tramp-get-remote-groups tramp-get-remote-uid))
              (eq? external-type 'tramp-file-name))
          (or (and (pair? args) (tramp-file-name-p (nth 0 args))
                   (tramp-make-tramp-file-name (nth 0 args)))
              ""))

         ;; A function.
         ((or (procedure? external-type) (symbol? external-type))
          (let ((fn (if (procedure? external-type)
                        external-type
                        (hashq-ref tramp--operation-functions external-type))))
            (if fn
                (apply fn operation args)
                (tramp-error #f 'remote-file-error
                             "Unknown file I/O primitive: %s" operation))))

         ;; Unknown file primitive.
         (else
          (if (memq 'remote-file-error (or (debug-ignored-errors) '()))
              #f
              (tramp-error #f 'remote-file-error
                           "Unknown file I/O primitive: %s" operation))))))

    (define (tramp-find-foreign-file-name-handler vec . rest)
      "Return foreign file name handler if exists."
      (when (tramp-file-name-p vec)
        (let loop ((handler tramp-foreign-file-name-handler-alist)
                   (res #f))
          (if (not (pair? handler))
              res
              (let* ((elt (car handler))
                     (func (car elt))
                     (ok (guard (err
                                  (else
                                   (set-car! elt (lambda args #f))
                                   (unless (memq 'remote-file-error
                                                 (or (debug-ignored-errors) '()))
                                     (tramp-error
                                      vec 'remote-file-error
                                      "Not a valid Tramp file name function `%s'"
                                      func))
                                   #f))
                           (if (procedure? func)
                               (func vec)
                               (let ((fn (hashq-ref tramp--operation-functions
                                                    func)))
                                 (if fn (fn vec)
                                     (error "void-function ~a" func)))))))
                (if ok
                    (cdr elt)
                    (loop (cdr handler) res)))))))

    ;;------------------------------------------------------------------
    ;; External operations and the backend handler registry
    ;;------------------------------------------------------------------

    (define tramp--backend-file-name-handler-alists '())
    ;; ^ The tree's stand-in for Emacs's `(symbol-value (intern (concat
    ;;   (symbol-name backend) "-file-name-handler-alist")))`: a list of
    ;;   `(KEY . ALIST)` entries filled by `tramp-register-backend-...'.

    (define (tramp-register-backend-file-name-handler-alist! key alist)
      "Register ALIST as the file name handler alist for KEY."
      (set! tramp--backend-file-name-handler-alists
            (cons (cons key alist)
                  (let loop ((regs tramp--backend-file-name-handler-alists)
                             (acc '()))
                    (cond ((not (pair? regs)) (reverse acc))
                          ((eq? (caar regs) key) (loop (cdr regs) acc))
                          (else (loop (cdr regs) (cons (car regs) acc)))))))
      alist)

    (define (%tramp-backend-alist backend)
      (let ((cell (assq backend tramp--backend-file-name-handler-alists)))
        (and cell (cdr cell))))

    (define tramp--external-operation-advice (make-hash-table ':test eq?))
    ;; ^ Advice is recorded here rather than installed with
    ;;   `advice-add': the tree's file primitives are plain procedures,
    ;;   not symbol function cells, so there is no cell to advise yet.

    (define (%tramp-alist-remove key alist)
      (let loop ((rest alist) (acc '()))
        (cond ((not (pair? rest)) (reverse acc))
              ((and (pair? (car rest)) (eq? (caar rest) key))
               (loop (cdr rest) acc))
              (else (loop (cdr rest) (cons (car rest) acc))))))

    (define (tramp-add-external-operation operation function backend . rest)
      "Add FUNCTION to Tramp BACKEND as handler for OPERATION."
      (let ((arg-type (if (pair? rest) (car rest) 'file)))
        (let ((alist (%tramp-backend-alist backend)))
          (when alist
            (unless (or (memq arg-type
                              '(file default-directory process tramp-file-name))
                        (procedure? arg-type) (symbol? arg-type))
              (tramp-error #f 'remote-file-error
                           "Unknown arg type: %s" arg-type))
            ;; Make BACKEND aware of the new operation.
            (tramp-register-backend-file-name-handler-alist!
             backend (cons (cons operation function) alist))
            (unless (%assq operation tramp-file-name-for-operation-external)
              ;; Make Tramp aware of the new operation.
              (set! tramp-file-name-for-operation-external
                    (cons (cons operation arg-type)
                          tramp-file-name-for-operation-external))
              (put 'tramp-file-name-handler 'operations
                   (cons operation
                         (or (get 'tramp-file-name-handler 'operations) '())))
              (hashq-set! tramp--external-operation-advice operation
                          (cons operation function)))
            #f))))

    (define (tramp-external-operation-p operation backend)
      "Check, whether Tramp BACKEND supports external OPERATION.
It returns the function registered as handler, or nil."
      (let ((alist (%tramp-backend-alist backend)))
        (and alist (alist-get operation alist))))

    (define (tramp-remove-external-operation operation backend)
      "Remove OPERATION from Tramp BACKEND as handler for OPERATION."
      (let ((alist (%tramp-backend-alist backend)))
        (when alist
          (tramp-register-backend-file-name-handler-alist!
           backend (%tramp-alist-remove operation alist))))
      ;; Check, whether OPERATION is still used in any backend.
      (unless (let loop ((regs tramp--backend-file-name-handler-alists))
                (and (pair? regs)
                     (or (alist-get operation (cdar regs))
                         (loop (cdr regs)))))
        ;; Make Tramp unaware of OPERATION.
        (set! tramp-file-name-for-operation-external
              (%tramp-alist-remove operation
                                   tramp-file-name-for-operation-external))
        (put 'tramp-file-name-handler 'operations
             (delq operation
                   (or (get 'tramp-file-name-handler 'operations) '())))
        (hashq-remove! tramp--external-operation-advice operation))
      #f)

    ;;------------------------------------------------------------------
    ;; The main handler
    ;;------------------------------------------------------------------

    (define (%tramp-call-foreign foreign operation args)
      (if (procedure? foreign)
          (apply foreign operation args)
          (let ((fn (hashq-ref tramp--operation-functions foreign)))
            (if fn
                (apply fn operation args)
                (tramp-error #f 'remote-file-error
                             "Not a valid Tramp file name function `%s'"
                             foreign)))))

    (define (tramp-file-name-handler operation . args)
      "Invoke Tramp file name handler for OPERATION and ARGS.
Fall back to normal file name handler if no Tramp file name handler exists."
      (let* ((filename (apply tramp-file-name-for-operation operation args))
             (ne (or (*non-essential*) (eq? operation 'file-remote-p))))
        (parameterize ((*non-essential* ne))
          (set! filename (tramp-replace-environment-variables filename))
          (if (tramp-tramp-file-p filename)
              (save-match-data
                (with-parsed-tramp-file-name filename #f
                  (let* ((current-connection (*tramp-current-connection*))
                         (foreign
                          (tramp-find-foreign-file-name-handler
                           v operation)))
                    ;; Set `tramp-current-connection'.
                    (unless (tramp-file-name-equal-p
                             v (let ((c (*tramp-current-connection*)))
                                 (and (pair? c) (car c))))
                      (*tramp-current-connection* (list v)))
                    (dynamic-wind
                     (lambda () #f)
                     (lambda ()
                       (if foreign
                           (let ((res
                                  (with-tramp-debug-message
                                      v (format "Running `%S'"
                                                (cons operation args))
                                    (with-tramp-saved-connection-properties
                                        v '(" process-name" " process-buffer")
                                      (tramp-flush-connection-property
                                       v " process-name")
                                      (tramp-flush-connection-property
                                       v " process-buffer")
                                      (%tramp-call-foreign
                                       foreign operation args)))))
                             (cond
                              ((eq? res 'non-essential)
                               (tramp-message
                                v 5 "Non-essential received in operation %s"
                                (cons operation args))
                               (tramp-backtrace v)
                               (tramp-run-real-handler operation args))
                              ((eq? res 'suppress)
                               (parameterize ((*inhibit-message* #t))
                                 (tramp-message
                                  v 1 "Suppress received in operation %s"
                                  (cons operation args))
                                 ((*tramp-cleanup-connection-function*) v #t)
                                 (tramp-run-real-handler operation args)))
                              (else res)))
                           (let ((res (tramp-run-real-handler operation args)))
                             (if (string? res)
                                 (tramp-drop-volume-letter res)
                                 res))))
                     (lambda ()
                       ;; Reset `tramp-current-connection'.
                       (unless (tramp-file-name-equal-p
                                (let ((c current-connection))
                                  (and (pair? c) (car c)))
                                (let ((c (*tramp-current-connection*)))
                                  (and (pair? c) (car c))))
                         (*tramp-current-connection*
                          current-connection)))))))
              ;; When `tramp-mode' is not enabled, or the file name is
              ;; quoted, we don't do anything.
              (tramp-run-real-handler operation args)))))

    (define (tramp-completion-file-name-handler operation . args)
      "Invoke Tramp file name completion handler for OPERATION and ARGS."
      (let ((fn (and (*tramp-mode*) (*minibuffer-completing-file-name*)
                     (%assq operation
                            tramp-completion-file-name-handler-alist))))
        (if fn
            (save-match-data
              (let ((proc (hashq-ref tramp--operation-functions (cdr fn))))
                (if proc
                    (apply proc args)
                    (tramp-run-real-handler operation args))))
            (tramp-run-real-handler operation args))))

    (define (tramp-autoload-file-name-handler operation . args)
      "Load Tramp file name handler, and perform OPERATION."
      (tramp-unload-file-name-handlers)
      (when (*tramp-mode*)
        (tramp-register-file-name-handlers))
      (if (procedure? operation)
          (apply operation args)
          (apply (%tramp-operation-function operation) args)))

    (define (tramp-register-autoload-file-name-handlers)
      "Add Tramp file name handlers to `file-name-handler-alist' during autoload."
      (unless (let loop ((a (*file-name-handler-alist*)))
                (and (pair? a)
                     (or (and (pair? (car a))
                              (eq? (cdr (car a))
                                   tramp-autoload-file-name-handler))
                         (loop (cdr a)))))
        (*file-name-handler-alist*
         (cons (cons tramp-autoload-file-name-regexp
                     tramp-autoload-file-name-handler)
               (*file-name-handler-alist*))))
      (put 'tramp-autoload-file-name-handler 'safe-magic #t)
      #f)

    (define (tramp-use-absolute-autoload-file-names)
      "Change Tramp autoload objects to use absolute file names."
      ;; Emacs's function walks the obarray for autoload objects; this
      ;; tree has no autoload objects, so there is nothing to rewrite.
      #f)

    (define (%tramp-handler-procedure-p handler)
      (or (eq? handler tramp-file-name-handler)
          (eq? handler tramp-completion-file-name-handler)
          (eq? handler tramp-autoload-file-name-handler)
          (and (symbol? handler)
               (string-prefix-p "tramp-" (symbol-name handler)))))

    (define (tramp-unload-file-name-handlers)
      "Unload Tramp file name handlers from `file-name-handler-alist'."
      (*file-name-handler-alist*
       (let loop ((a (*file-name-handler-alist*)) (acc '()))
         (cond ((not (pair? a)) (reverse acc))
               ((and (pair? (car a))
                     (%tramp-handler-procedure-p (cdr (car a))))
                (loop (cdr a) acc))
               (else (loop (cdr a) (cons (car a) acc))))))
      #f)

    (add-hook tramp-unload-hook tramp-unload-file-name-handlers)

    (define (tramp-register-file-name-handlers)
      "Add Tramp file name handlers to `file-name-handler-alist'."
      (tramp-unload-file-name-handlers)
      (let ((entry (cons tramp-file-name-regexp tramp-file-name-handler)))
        (unless (member entry (*file-name-handler-alist*))
          (*file-name-handler-alist*
           (cons entry (*file-name-handler-alist*)))))
      (put 'tramp-file-name-handler 'safe-magic #t)
      (let ((entry (cons tramp-completion-file-name-regexp
                         tramp-completion-file-name-handler)))
        (unless (member entry (*file-name-handler-alist*))
          (*file-name-handler-alist*
           (cons entry (*file-name-handler-alist*)))))
      (put 'tramp-completion-file-name-handler 'safe-magic #t)
      (put 'tramp-completion-file-name-handler 'operations
           (map car tramp-completion-file-name-handler-alist))
      #f)

    (*tramp-register-file-name-handlers-function*
     tramp-register-file-name-handlers)

    (define (tramp-register-foreign-file-name-handler
             func handler . rest)
      "Register (FUNC . HANDLER) in `tramp-foreign-file-name-handler-alist'."
      (let ((append-flag (and (pair? rest) (car rest)))
            (entry (cons func handler)))
        (set! tramp-foreign-file-name-handler-alist
              (if append-flag
                  (append tramp-foreign-file-name-handler-alist
                          (list entry))
                  (if (member entry tramp-foreign-file-name-handler-alist)
                      tramp-foreign-file-name-handler-alist
                      (cons entry tramp-foreign-file-name-handler-alist)))))
      (let* ((alist (or (%tramp-backend-alist handler)
                        (%tramp-backend-alist
                         (and (symbol? handler)
                              (string->symbol
                               (string-append (symbol->string handler)
                                              "-alist"))))))
             (ops (and alist (map car alist))))
        (when ops
          (put 'tramp-file-name-handler 'operations
               (seq-union (or (get 'tramp-file-name-handler 'operations) '())
                          ops))))
      #f)

    (define (tramp-exists-file-name-handler operation . args)
      "Check, whether OPERATION runs a file name handler."
      (ignore-errors
        (let* ((buf (current-buffer))
               (old-bfn (buffer-file-name buf))
               (old-dir (default-directory))
               (old-fnha (*file-name-handler-alist*))
               (fnha (*file-name-handler-alist*))
               (check-operation operation)
               (real-fn (if (procedure? operation)
                            operation
                            (%tramp-operation-function operation))))
          (dynamic-wind
           (lambda () #f)
           (lambda ()
             (set!buffer-file-name buf "/")
             (set!buffer-default-directory buf "/")
             (*file-name-handler-alist*
              (list
               (cons "/"
                     (lambda (op . op-args)
                       (if (equal? check-operation op)
                           op
                           (parameterize ((*file-name-handler-alist* fnha))
                             (apply real-fn op-args)))))))
             (equal? (apply real-fn args) operation))
           (lambda ()
             (set!buffer-file-name buf old-bfn)
             (set!buffer-default-directory buf old-dir)
             (*file-name-handler-alist* old-fnha))))))

    (define *tramp-list-remote-buffers-function*
      (make-parameter (lambda () #f)))
    ;; ^ `tramp-cmds.el`'s; seam until that library is ported.

    (define (tramp-command-completion-p _symbol buffer)
      "A predicate for Tramp interactive commands."
      (tramp-tramp-file-p (tramp-get-default-directory buffer)))

    (define (tramp-active-command-completion-p _symbol _buffer)
      "A predicate for Tramp interactive commands.
They are completed by `M-x TAB' only if there's an active connection or buffer."
      (or (and (hash-table-p tramp-cache-data)
               (not (zerop (hash-table-count tramp-cache-data))))
          ((*tramp-list-remote-buffers-function*))))

    (define (tramp-connectable-p vec-or-filename)
      "Check if it is possible to connect the remote host without side-effects."
      (or (not (*non-essential*))
          (parameterize ((*tramp-verbose* 0))
            (let ((vec (tramp-ensure-dissected-file-name vec-or-filename)))
              (and vec
                   (let ((p (tramp-get-process vec)))
                     (and (process-live-p p)
                          (tramp-get-connection-property p "connected"))))))))


    ;;------------------------------------------------------------------
    ;; File name handler functions for completion mode (`tramp.el:2981')
    ;;
    ;; These handlers are the seven entries of
    ;; `tramp-completion-file-name-handler-alist'; each is registered in
    ;; `tramp--operation-functions` after its definition so the
    ;; completion handler can find it (there is no function obarray).
    ;;------------------------------------------------------------------

    (define tramp--completion-functions (make-hash-table ':test eq?))
    ;; ^ Stand-in for Emacs's function obarray for the completion parser
    ;;   functions named in `tramp-completion-function-alist'. Emacs
    ;;   `funcall's the symbol; here the procedures are registered under
    ;;   their Emacs names and `%tramp-completion-function` resolves either
    ;;   a procedure or a registered symbol.
    (define (tramp-register-completion-function! name function)
      "Register FUNCTION as the completion parser named NAME."
      (hashq-set! tramp--completion-functions name function)
      function)
    (define (%tramp-completion-function function)
      (cond ((procedure? function) function)
            ((symbol? function)
             (let ((proc (hashq-ref tramp--completion-functions function)))
               (if proc proc (error "Void function: ~a" function))))
            (else function)))

    (define (tramp-completion-handle-expand-file-name filename . rest)
      "Like `expand-file-name' for partial Tramp files."
      (let ((directory (if (pair? rest) (car rest) #f)))
        ;; We need special handling only when a method is needed.  Then we
        ;; check, whether DIRECTORY is "/method:" or "/[method/".
        (tramp-drop-volume-letter
         (let ((dir (or directory (default-directory) "/")))
           (cond
            ((file-name-absolute-p filename)
             ;; FILENAME could be like "~/".  We must expand this.
             (tramp-run-real-handler 'expand-file-name
                                     (list filename directory)))
            ((and (eq? (*tramp-syntax*) 'simplified)
                  (string-suffix-p tramp-postfix-host-format dir))
             (concat dir filename))
            ((string-match-p
              (rx (regexp tramp-prefix-regexp)
                  (* (regexp tramp-remote-file-name-spec-regexp)
                     (regexp tramp-postfix-hop-regexp))
                  (? (regexp tramp-method-regexp)
                     (regexp tramp-postfix-method-regexp)
                     (? (regexp tramp-user-regexp)
                        (regexp tramp-postfix-user-regexp)))
                  eos)
              dir)
             (concat dir filename))
            (else (tramp-run-real-handler 'expand-file-name
                                          (list filename directory))))))))
    ;; ^ GNU Emacs's `tramp-completion-handle-expand-file-name'
    ;;   (`tramp.el:3004').

    ;; This is needed in pcomplete.el.
    (define (tramp-completion-handle-file-directory-p filename)
      "Like `file-directory-p' for partial Tramp files."
      ;; We need special handling only when a method is needed.  Then we
      ;; regard all files "/method:" or "/[method/" as existent, if
      ;; "method" is a valid Tramp method.
      (or (and (cond
                ;; Completion styles like `flex' and `substring' check for
                ;; the file name "/".  This does exist.
                ((string-equal filename tramp-prefix-format) #t)
                ;; Is it a valid method?
                ((and (not (string-empty-p tramp-postfix-method-format))
                      (string-match
                       (rx
                        (regexp tramp-prefix-regexp)
                        (* (regexp tramp-remote-file-name-spec-regexp)
                           (regexp tramp-postfix-hop-regexp))
                        (group-n 9 (regexp tramp-method-regexp))
                        (| (regexp tramp-postfix-method-regexp) eos))
                       filename))
                 (assoc (match-string 9 filename) tramp-methods))
                ;; Is it a completion file name?
                ((string-match-p tramp-completion-file-name-regexp filename)
                 #t))
               #t)
          (tramp-run-real-handler 'file-directory-p (list filename))))

    (define (tramp-completion-handle-file-exists-p filename)
      "Like `file-exists-p' for partial Tramp files."
      ;; We need special handling only when a method is needed.  Then we
      ;; regard all files "/method:" or "/[method/" as existent, if
      ;; "method" is a valid Tramp method.
      (or (and (cond
                ;; Completion styles like `flex' and `substring' check for
                ;; the file name "/".  This does exist.
                ((string-equal filename "/") #t)
                ;; Is it a valid method?
                ((and (not (string-empty-p tramp-postfix-method-format))
                      (string-match
                       (rx
                        (regexp tramp-prefix-regexp)
                        (* (regexp tramp-remote-file-name-spec-regexp)
                           (regexp tramp-postfix-hop-regexp))
                        (group-n 9 (regexp tramp-method-regexp))
                        (| (regexp tramp-postfix-method-regexp) eos))
                       filename))
                 (assoc (match-string 9 filename) tramp-methods))
                ;; Is it a completion file name?
                ((string-match-p tramp-completion-file-name-regexp filename)
                 #t))
               #t)
          (tramp-run-real-handler 'file-exists-p (list filename))))

    (define *tramp-fnac-add-trailing-slash* (make-parameter #t))
    ;; ^ GNU Emacs's `tramp-fnac-add-trailing-slash' (`tramp.el:3098'):
    ;;   whether `file-name-all-completions' shall add a trailing slash.
    ;;   It is `let`-bound in `tramp-completion-handle-file-name-all-completions`
    ;;   and by backends, so by the project's convention it is a parameter.

    (define-syntax tramp-skeleton-file-name-all-completions
      ;; GNU Emacs's `tramp-skeleton-file-name-all-completions'
      ;; (`tramp.el:3103'); BODY is the backend specific code.
      ;;
      ;; `tramp-fnac-add-trailing-slash' and `completion-regexp-list' are
      ;; the starred parameters of this tree.
      (syntax-rules ()
        ((_ filename directory body ...)
         (ignore-error file-missing
          (all-completions
           filename
           (if (file-directory-p directory)
               (seq-uniq
                (delq #f
                 (let* ((remote-file-name-inhibit-cache
                         (tramp-suppress-remote-file-name-inhibit-cache))
                        (result
                         (parameterize
                             ((*case-fold-search*
                               (*read-file-name-completion-ignore-case*)))
                           (if (tramp-tramp-file-p directory)
                               (let* ((v (tramp-dissect-file-name
                                          (expand-file-name directory)))
                                      (localname (tramp-file-name-localname v)))
                                 (if (and (not (string-search "/" filename))
                                          (tramp-connectable-p v))
                                     (with-tramp-file-property
                                         v localname
                                         (format "file-name-all-completions-%s"
                                                 *tramp-fnac-add-trailing-slash*)
                                       ;; Mark directories, including
                                       ;; symlinks to directories.
                                       (mapcar
                                        (lambda (x)
                                          (let ((f (file-name-concat
                                                    directory x)))
                                            (if (and *tramp-fnac-add-trailing-slash*
                                                     (not (string-suffix-p "/" x))
                                                     (file-directory-p f))
                                                (concat x "/") x)))
                                        ;; Some storage systems do not
                                        ;; return "." and "..".
                                        (seq-union
                                         (seq-difference
                                          (begin body ...) '("." ".."))
                                         '("./" "../"))))
                                     #f))
                               (begin body ...)))))
                   ;; Discriminate over `completion-regexp-list'.
                   (if (pair? (*completion-regexp-list*))
                       (mapcar
                        (lambda (x)
                          (if (string? x)
                              (let loop ((elts (*completion-regexp-list*)))
                                (cond
                                 ((not (pair? elts)) x)
                                 ((string-match-p (car elts) x)
                                  (loop (cdr elts)))
                                 (else #f)))
                              #f))
                        result)
                       result))))
               #f))))))

    (define *tramp--last-hop-directory* (make-parameter #f))
    ;; ^ GNU Emacs's `tramp--last-hop-directory' (`tramp.el:3152').
    ;;   Set inside the completion handler and `let`-bound there, so it is
    ;;   a parameter here rather than a plain variable.

    ;; Method, host name and user name completion.
    ;; `tramp-completion-dissect-file-name' returns a list of
    ;; `tramp-file-name' structures.  For all of them we return possible
    ;; completions.
    (define (tramp-completion-handle-file-name-all-completions filename directory)
      "Like `file-name-all-completions' for partial Tramp files."
      (parameterize ((*tramp-fnac-add-trailing-slash* #f))
        (tramp-skeleton-file-name-all-completions
            filename directory
          (parameterize ((*tramp--last-hop-directory* #f))
            (let* ((fullname
                    (tramp-drop-volume-letter
                     (expand-file-name filename directory)))
                   (directory (tramp-drop-volume-letter directory))
                   (hop #f)
                   (result '())
                   (result1 '()))

              ;; Suppress hop from completion.
              (when (string-match
                     (rx
                      (regexp tramp-prefix-regexp)
                      (group (+ (regexp tramp-remote-file-name-spec-regexp)
                                (regexp tramp-postfix-hop-regexp))))
                     fullname)
                (set! hop (match-string 1 fullname))
                (set! fullname (replace-match "" #f #f fullname 1))
                (*tramp--last-hop-directory*
                 (tramp-make-tramp-file-name (tramp-dissect-hop-name hop))))

              (parameterize ((*tramp-default-user* #f)
                             (*tramp-default-user-alist* '())
                             (*tramp-default-host* #f)
                             (*tramp-default-host-alist* '()))

                ;; Possible completion structures.
                (for-each
                 (lambda (elt)
                   (let* ((method (tramp-file-name-method elt))
                          (user (tramp-file-name-user elt))
                          (host (tramp-file-name-host elt))
                          (localname (tramp-file-name-localname elt))
                          (m (tramp-find-method method user host))
                          (all-user-hosts '()))

                     (unless localname ;; Nothing to complete.
                       (if (or user host)
                           ;; Method dependent user / host combinations.
                           (begin
                             (mapc
                              (lambda (x)
                                (set! all-user-hosts
                                      (append
                                       all-user-hosts
                                       (or ((%tramp-completion-function
                                             (nth 0 x))
                                            (nth 1 x))
                                           '()))))
                              (tramp-get-completion-function m))

                             (set! result
                                   (append
                                    result
                                    (mapcar
                                     (lambda (x)
                                       (tramp-get-completion-user-host
                                        method user host
                                        (nth 0 x) (nth 1 x)))
                                     all-user-hosts))))

                         ;; Possible methods.
                         (set! result
                               (append result
                                       (tramp-get-completion-methods
                                        m hop)))))))
                 (tramp-completion-dissect-file-name fullname))

                ;; Add hop.
                (for-each
                 (lambda (elt)
                   (if elt
                       (begin
                         (set! elt (replace-regexp-in-string
                                    tramp-prefix-regexp
                                    (concat tramp-prefix-format hop) elt))
                         (set! result1
                               (cons (%substring elt (%length directory))
                                     result1)))))
                 result)

                ;; Complete local parts.
                (append
                 result1
                 (ignore-errors
                   (tramp-run-real-handler
                    'file-name-all-completions
                    (list filename directory))))))))))

    ;; Method, host name and user name completion for a file.
    (define (tramp-completion-handle-file-name-completion
             filename directory . rest)
      "Like `file-name-completion' for partial Tramp files.
It ignores PREDICATE, because there's no meaningful result."
      ;; Suppress eager completion on not connected hosts.
      (parameterize ((*non-essential* #t))
        (try-completion
         filename
         (mapcar (lambda (x) (list x))
                 (file-name-all-completions filename directory)))))

    ;; I misuse a little bit the `tramp-file-name' structure in order to
    ;; handle completion possibilities for partial methods / user names /
    ;; host names.  Return value is a list of `tramp-file-name' structures
    ;; according to possible completions.  If "localname" is non-nil it
    ;; means there shouldn't be a completion anymore.
    (define (tramp-completion-dissect-file-name name)
      "Return a list of `tramp-file-name' structures for NAME.
They are collected by `tramp-completion-dissect-file-name1'."
      ;; We don't need a special handling for "user%domain", because "%"
      ;; is also hit by `tramp-user-regexp'.  "host#port" is normalized
      ;; for IPv6 hosts.
      (let ((internal-name
             (replace-regexp-in-string
              (rx (regexp tramp-postfix-ipv6-regexp)
                  (regexp tramp-prefix-port-regexp))
              tramp-prefix-port-format name))
            ;; "/method" "/[method"
            (tramp-completion-file-name-structure1
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (? (regexp tramp-completion-method-regexp))) eol)
              1 #f #f #f))
            ;; "/method:user" "/[method/user"
            (tramp-completion-file-name-structure2
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (group (? (regexp tramp-user-regexp))) eol)
              1 2 #f #f))
            ;; "/method:host" "/[method/host"
            (tramp-completion-file-name-structure3
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (group (? (regexp tramp-host-regexp))) eol)
              1 #f 2 #f))
            ;; "/method:[ipv6" "/[method/ipv6"
            (tramp-completion-file-name-structure4
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (regexp tramp-prefix-ipv6-regexp)
               (group (? (regexp tramp-ipv6-regexp))) eol)
              1 #f 2 #f))
            ;; "/method:user@host" "/[method/user@host"
            (tramp-completion-file-name-structure5
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (group (regexp tramp-user-regexp))
               (regexp tramp-postfix-user-regexp)
               (group (? (regexp tramp-host-regexp))) eol)
              1 2 3 #f))
            ;; "/method:user@[ipv6" "/[method/user@ipv6"
            (tramp-completion-file-name-structure6
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (group (regexp tramp-user-regexp))
               (regexp tramp-postfix-user-regexp)
               (regexp tramp-prefix-ipv6-regexp)
               (group (? (regexp tramp-ipv6-regexp))) eol)
              1 2 3 #f))
            ;; "/method:host#port" "/[method/host#port"
            (tramp-completion-file-name-structure7
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (group (regexp tramp-host-regexp)
                      (regexp tramp-prefix-port-regexp)
                      (? (regexp tramp-port-regexp)))
               eol)
              1 #f 2 #f))
            ;; "/method:[ipv6]#port" "/[method/ipv6#port"
            (tramp-completion-file-name-structure8
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (regexp tramp-prefix-ipv6-regexp)
               (group (regexp tramp-ipv6-regexp)
                      (regexp tramp-prefix-port-regexp)
                      (? (regexp tramp-port-regexp)))
               eol)
              1 #f 2 #f))
            ;; "/method:user@host#port" "/[method/user@host#port"
            (tramp-completion-file-name-structure9
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (group (regexp tramp-user-regexp))
               (regexp tramp-postfix-user-regexp)
               (group (regexp tramp-host-regexp)
                      (regexp tramp-prefix-port-regexp)
                      (? (regexp tramp-port-regexp)))
               eol)
              1 2 3 #f))
            ;; "/method:user@[ipv6]#port" "/[method/user@ipv6#port"
            (tramp-completion-file-name-structure10
             (list
              (rx
               (regexp tramp-prefix-regexp)
               (group (regexp tramp-method-regexp))
               (regexp tramp-postfix-method-regexp)
               (group (regexp tramp-user-regexp))
               (regexp tramp-postfix-user-regexp)
               (regexp tramp-prefix-ipv6-regexp)
               (group (regexp tramp-ipv6-regexp)
                      (regexp tramp-prefix-port-regexp)
                      (? (regexp tramp-port-regexp)))
               eol)
              1 2 3 #f)))
        (seq-keep
         (lambda (structure)
           (tramp-completion-dissect-file-name1 structure internal-name))
         (list
          tramp-completion-file-name-structure1
          tramp-completion-file-name-structure2
          tramp-completion-file-name-structure3
          tramp-completion-file-name-structure4
          tramp-completion-file-name-structure5
          tramp-completion-file-name-structure6
          tramp-completion-file-name-structure7
          tramp-completion-file-name-structure8
          tramp-completion-file-name-structure9
          tramp-completion-file-name-structure10))))

    (define (tramp-completion-dissect-file-name1 structure name)
      "Return a `tramp-file-name' structure for NAME matching STRUCTURE.
The structure consists of remote method, remote user,
remote host and localname (filename on remote host)."
      (save-match-data
        (if (string-match (nth 0 structure) name)
            (make-tramp-file-name
             ':method (and (nth 1 structure)
                           (match-string (nth 1 structure) name))
             ':user (and (nth 2 structure)
                         (match-string (nth 2 structure) name))
             ':host (and (nth 3 structure)
                         (match-string (nth 3 structure) name)))
            #f)))

    ;; This function returns all possible method completions, adding the
    ;; trailing method delimiter.
    (define (tramp-get-completion-methods partial-method . rest)
      "Return all method completions for PARTIAL-METHOD.
If MULTI-HOP is non-nil, return only multi-hop capable methods."
      (let ((multi-hop (if (pair? rest) (car rest) #f))
            (partial (or partial-method "")))
        (seq-keep
         (lambda (method)
           (and method (string-prefix-p partial method)
                (or (not multi-hop)
                    (tramp-multi-hop-p (make-tramp-file-name ':method method)))
                (tramp-completion-make-tramp-file-name
                 method #f #f #f)))
         (mapcar car tramp-methods))))

    ;; Compares partial user and host names with possible completions.
    (define (tramp-get-completion-user-host
             method partial-user partial-host user host)
      "Return the most expanded string for user and host name completion.
PARTIAL-USER must match USER, PARTIAL-HOST must match HOST."
      (cond

       ((and partial-user partial-host)
        (if (and host (string-prefix-p partial-host host)
                 (string-equal partial-user (or user partial-user)))
            (set! user partial-user)
            (begin
              (set! user #f)
              (set! host #f))))

       (partial-user
        (set! host #f)
        (unless (and user (string-prefix-p partial-user user))
          (set! user #f)))

       (partial-host
        (set! user #f)
        (unless (and host (string-prefix-p partial-host host))
          (set! host #f)))

       (else (set! user #f)
             (set! host #f)))

      (if (not (zerop (+ (%length user) (%length host))))
          (tramp-completion-make-tramp-file-name method user host #f)
          #f))

    (define (tramp-completion-handle-file-name-directory filename)
      "Like `file-name-directory' for partial Tramp files."
      ;; We need special handling only when a method is needed.  Then we
      ;; return "/method:" or "/[method/", if "method" is a valid Tramp
      ;; method.  In the `separate' file name syntax, we return "/[" when
      ;; `filename' is "/[string" w/o a trailing method separator "/".
      (cond
       ((string-match
         (rx (group (regexp tramp-prefix-regexp)
                    (* (regexp tramp-remote-file-name-spec-regexp)
                       (regexp tramp-postfix-hop-regexp)))
             (? (regexp tramp-completion-method-regexp)) eos)
         filename)
        (match-string 1 filename))
       ((and (string-match
              (rx (group
                   (regexp tramp-prefix-regexp)
                   (* (regexp tramp-remote-file-name-spec-regexp)
                      (regexp tramp-postfix-hop-regexp))
                   (group (regexp tramp-method-regexp))
                   (regexp tramp-postfix-method-regexp)
                   (? (regexp tramp-user-regexp)
                      (regexp tramp-postfix-user-regexp)))
                  (? (| (regexp tramp-host-regexp)
                        (: (regexp tramp-prefix-ipv6-regexp)
                           (? (regexp tramp-ipv6-regexp)
                              (? (regexp tramp-postfix-ipv6-regexp))))))
                  eos)
              filename)
             ;; Is it a valid method?
             (or (tramp-string-empty-or-nil-p (match-string 2 filename))
                 (assoc (match-string 2 filename) tramp-methods)))
        (match-string 1 filename))
       (else (tramp-run-real-handler 'file-name-directory (list filename)))))

    (define (tramp-completion-handle-file-name-nondirectory filename)
      "Like `file-name-nondirectory' for partial Tramp files."
      (string-replace (file-name-directory filename) "" filename))

    (define (tramp-parse-default-user-host method)
      "Return a list of (user host) tuples allowed to access for METHOD.
This function is added always in `tramp-get-completion-function'
for all methods.  Resulting data are derived from default settings."
      (let ((user (tramp-find-user method #f #f))
            (host (tramp-find-host method #f #f)))
        (if (or user host)
            (list (list user host))
            #f)))

    (define-custom *tramp-completion-multi-hop-methods* '()
      "Methods for which to provide completions over multi-hop connections."
      :version "30.1"
      :type '(repeat (string :tag "Method name"))
      :link '(info-link :tag "Tramp manual" "(tramp) Ad-hoc multi-hops"))

    (define-custom *tramp-completion-use-auth-sources* (*auth-source-do-cache*)
      "Whether to use `auth-source-search' for completion of user and host names.
This could be disturbing, if it requires a password / passphrase,
as for \"~/.authinfo.gpg\"."
      :version "27.1"
      :type 'boolean
      :link '(info-link :tag "Tramp manual" "(tramp) File name completion"))

    (define (tramp-parse-auth-sources method)
      "Return a list of (user host) tuples allowed to access for METHOD.
This function is added always in `tramp-get-completion-function'
for all methods.  Resulting data are derived from default settings."
      (and (*tramp-completion-use-auth-sources*)
           (seq-uniq
            (seq-keep
             (lambda (x) (list (plist-get x ':user) (plist-get x ':host)))
             (auth-source-search
              ':port method ':require '(:port)
              ':max most-positive-fixnum)))))

    ;; Generic function.
    (define (tramp-parse-group regexp match-level skip-chars)
      "Return a (user host) tuple allowed to access.
User is always nil."
      (let ((result #f))
        (when (re-search-forward regexp (line-end-position) #t)
          (set! result (list #f (match-string match-level))))
        (or
         (> (skip-chars-forward skip-chars) 0)
         (forward-line 1))
        result))

    ;; Generic function.
    (define (tramp-parse-file filename function)
      "Return a list of (user host) tuples allowed to access.
User is always nil."
      ;; On Windows, there are problems in completion when
      ;; `default-directory' is remote.
      (call-with-buffer-local
       'default-directory tramp-compat-temporary-file-directory
       (lambda ()
         (if (file-readable-p filename)
             (with-temp-buffer
               (insert-file-contents-literally filename)
               (goto-char (point-min))
               (seq-uniq
                (delq #f
                      (let loop ((acc '()))
                        (if (eobp)
                            (reverse acc)
                            (let ((item ((%tramp-completion-function function))))
                              (loop (if item (cons item acc) acc))))))))
             #f))))

    (define (tramp-parse-rhosts filename)
      "Return a list of (user host) tuples allowed to access.
Either user or host may be nil."
      (tramp-parse-file filename tramp-parse-rhosts-group))

    (define (tramp-parse-rhosts-group)
      "Return a (user host) tuple allowed to access.
Either user or host may be nil."
      (let ((result #f)
            (regexp
             (rx
              bol (group (regexp tramp-host-regexp))
              (? (+ blank) (group (regexp tramp-user-regexp))))))
        (when (re-search-forward regexp (line-end-position) #t)
          (set! result (list (match-string 2) (match-string 1))))
        (forward-line 1)
        result))

    (define (tramp-parse-shosts filename)
      "Return a list of (user host) tuples allowed to access.
User is always nil."
      (tramp-parse-file filename tramp-parse-shosts-group))

    (define (tramp-parse-shosts-group)
      "Return a (user host) tuple allowed to access.
User is always nil."
      (tramp-parse-group
       (rx bol (group (| (regexp tramp-ipv6-regexp)
                         (regexp tramp-host-regexp))))
       1 ","))

    (define (tramp-parse-sconfig filename)
      "Return a list of (user host) tuples allowed to access.
User is always nil."
      (tramp-parse-file filename tramp-parse-sconfig-group))

    (define (tramp-parse-sconfig-group)
      "Return a (user host) tuple allowed to access.
User is always nil."
      (tramp-parse-group
       (rx
        (| (: bol (* blank) "Host")
           (: bol (+ nonl)) ;; ???
           (group (regexp tramp-host-regexp))))
       1 (rx blank)))

    ;; Generic function.
    (define (tramp-parse-shostkeys-sknownhosts dirname regexp)
      "Return a list of (user host) tuples allowed to access.
User is always nil."
      ;; On Windows, there are problems in completion when
      ;; `default-directory' is remote.
      (call-with-buffer-local
       'default-directory tramp-compat-temporary-file-directory
       (lambda ()
         (let ((files (and (file-directory-p dirname)
                           (directory-files dirname))))
           (let loop ((rest (or files '())) (acc '()))
             (if (not (pair? rest))
                 (reverse acc)
                 (let ((f (car rest)))
                   (if (and (not (string-match-p (rx bol (** 1 2 ".") eol) f))
                            (string-match regexp f))
                       (loop (cdr rest)
                             (cons (list #f (match-string 1 f)) acc))
                       (loop (cdr rest) acc)))))))))

    (define (tramp-parse-shostkeys dirname)
      "Return a list of (user host) tuples allowed to access.
User is always nil."
      (tramp-parse-shostkeys-sknownhosts
       dirname
       (rx bol "key_" (+ digit) "_"
           (group (regexp tramp-host-regexp)) ".pub" eol)))

    (define (tramp-parse-sknownhosts dirname)
      "Return a list of (user host) tuples allowed to access.
User is always nil."
      (tramp-parse-shostkeys-sknownhosts
       dirname
       (rx
        bol (group (regexp tramp-host-regexp))
        ".ssh-" (| "dss" "rsa") ".pub" eol)))

    (define (tramp-parse-hosts filename)
      "Return a list of (user host) tuples allowed to access.
User is always nil."
      (tramp-parse-file filename tramp-parse-hosts-group))

    (define (tramp-parse-hosts-group)
      "Return a (user host) tuple allowed to access.
User is always nil."
      (tramp-parse-group
       (rx bol (group (| (regexp tramp-ipv6-regexp)
                         (regexp tramp-host-regexp))))
       1 (rx blank)))

    (define (tramp-parse-passwd filename)
      "Return a list of (user host) tuples allowed to access.
Host is always \"localhost\"."
      (with-tramp-connection-property #f "parse-passwd"
        (if (executable-find "getent")
            (with-temp-buffer
              (if (zerop (tramp-call-process
                          #f "getent" #f #t #f "passwd"))
                  (begin
                    (goto-char (point-min))
                    (let loop ((acc '()))
                      (if (eobp)
                          (reverse acc)
                          (let ((item (tramp-parse-passwd-group)))
                            (loop (if item (cons item acc) acc))))))
                  #f))
            (tramp-parse-file filename tramp-parse-passwd-group))))

    (define (tramp-parse-passwd-group)
      "Return a (user host) tuple allowed to access.
Host is always \"localhost\"."
      (let ((result #f)
            (regexp (rx bol (group (regexp tramp-user-regexp)) ":")))
        (when (re-search-forward regexp (line-end-position) #t)
          (set! result (list (match-string 1) "localhost")))
        (forward-line 1)
        result))

    (define (tramp-parse-etc-group filename)
      "Return a list of (group host) tuples allowed to access.
Host is always \"localhost\"."
      (with-tramp-connection-property #f "parse-group"
        (if (executable-find "getent")
            (with-temp-buffer
              (if (zerop (tramp-call-process
                          #f "getent" #f #t #f "group"))
                  (begin
                    (goto-char (point-min))
                    (let loop ((acc '()))
                      (if (eobp)
                          (reverse acc)
                          (let ((item (tramp-parse-etc-group-group)))
                            (loop (if item (cons item acc) acc))))))
                  #f))
            (tramp-parse-file filename tramp-parse-etc-group-group))))

    (define (tramp-parse-etc-group-group)
      "Return a (group host) tuple allowed to access.
Host is always \"localhost\"."
      (let ((result #f)
            (split
             (string-split
              (buffer-substring (point) (line-end-position)) ":")))
        (when (member (user-login-name)
                      (string-split (nth 3 split) "," 'omit))
          (set! result (list (nth 0 split) "localhost")))
        (forward-line 1)
        result))

    (define (tramp-parse-netrc filename)
      "Return a list of (user host) tuples allowed to access.
User may be nil."
      (seq-uniq
       (seq-keep
        (lambda (item)
          (if (assoc "machine" item)
              (list (cdr (assoc "login" item)) (cdr (assoc "machine" item)))
              #f))
        (auth-source-netrc-parse-all filename))))

    (define (tramp-parse-putty registry-or-dirname)
      "Return a list of (user host) tuples allowed to access.
User is always nil."
      (if (eq? system-type 'windows-nt)
          (with-tramp-connection-property #f "parse-putty"
            (with-temp-buffer
              (if (zerop (tramp-call-process
                          #f "reg" #f #t #f
                          "query" registry-or-dirname))
                  (begin
                    (goto-char (point-min))
                    (let loop ((acc '()))
                      (if (eobp)
                          (reverse acc)
                          (let ((item (tramp-parse-putty-group
                                       registry-or-dirname)))
                            (loop (if item (cons item acc) acc))))))
                  #f)))
          ;; UNIX case.
          (tramp-parse-shostkeys-sknownhosts
           registry-or-dirname
           (rx bol (group (regexp tramp-host-regexp)) eol))))

    (define (tramp-parse-putty-group registry)
      "Return a (user host) tuple allowed to access.
User is always nil."
      (let ((result #f)
            (regexp (rx (literal registry) "\\" (group (+ nonl)))))
        (when (re-search-forward regexp (line-end-position) #t)
          (set! result (list #f (match-string 1))))
        (forward-line 1)
        result))

    ;; Register the completion handlers in the operation table, as
    ;; Emacs resolves their symbols through the function obarray.
    (for-each
     (lambda (entry)
       (tramp-register-operation-function! (car entry) (cdr entry)))
     (list (cons 'tramp-completion-handle-expand-file-name
                 tramp-completion-handle-expand-file-name)
           (cons 'tramp-completion-handle-file-directory-p
                 tramp-completion-handle-file-directory-p)
           (cons 'tramp-completion-handle-file-exists-p
                 tramp-completion-handle-file-exists-p)
           (cons 'tramp-completion-handle-file-name-all-completions
                 tramp-completion-handle-file-name-all-completions)
           (cons 'tramp-completion-handle-file-name-completion
                 tramp-completion-handle-file-name-completion)
           (cons 'tramp-completion-handle-file-name-directory
                 tramp-completion-handle-file-name-directory)
           (cons 'tramp-completion-handle-file-name-nondirectory
                 tramp-completion-handle-file-name-nondirectory)))

    ;; Register the parser functions for `tramp-get-completion-function'.
    (for-each
     (lambda (entry)
       (tramp-register-completion-function! (car entry) (cdr entry)))
     (list (cons 'tramp-parse-default-user-host
                 tramp-parse-default-user-host)
           (cons 'tramp-parse-auth-sources tramp-parse-auth-sources)
           (cons 'tramp-parse-connection-properties
                 tramp-parse-connection-properties)
           (cons 'tramp-parse-group tramp-parse-group)
           (cons 'tramp-parse-file tramp-parse-file)
           (cons 'tramp-parse-rhosts tramp-parse-rhosts)
           (cons 'tramp-parse-rhosts-group tramp-parse-rhosts-group)
           (cons 'tramp-parse-shosts tramp-parse-shosts)
           (cons 'tramp-parse-shosts-group tramp-parse-shosts-group)
           (cons 'tramp-parse-sconfig tramp-parse-sconfig)
           (cons 'tramp-parse-sconfig-group tramp-parse-sconfig-group)
           (cons 'tramp-parse-shostkeys-sknownhosts
                 tramp-parse-shostkeys-sknownhosts)
           (cons 'tramp-parse-shostkeys tramp-parse-shostkeys)
           (cons 'tramp-parse-sknownhosts tramp-parse-sknownhosts)
           (cons 'tramp-parse-hosts tramp-parse-hosts)
           (cons 'tramp-parse-hosts-group tramp-parse-hosts-group)
           (cons 'tramp-parse-passwd tramp-parse-passwd)
           (cons 'tramp-parse-passwd-group tramp-parse-passwd-group)
           (cons 'tramp-parse-etc-group tramp-parse-etc-group)
           (cons 'tramp-parse-etc-group-group tramp-parse-etc-group-group)
           (cons 'tramp-parse-netrc tramp-parse-netrc)
           (cons 'tramp-parse-putty tramp-parse-putty)
           (cons 'tramp-parse-putty-group tramp-parse-putty-group)))

    (define-command (inhibit-remote-files)
      "Deactivate remote file names."
      (interactive)
      (when (*tramp-cleanup-all-connections-function*)
        ((*tramp-cleanup-all-connections-function*)))
      (tramp-unload-file-name-handlers)
      (*tramp-mode* #f)
      #f)

    (define-syntax without-remote-files
      ;; Run BODY with remote file names temporarily deactivated.
      (syntax-rules ()
        ((_ body ...)
         (parameterize ((*tramp-mode* #f)
                        (*file-name-handler-alist*
                         (copy-tree (*file-name-handler-alist*))))
           (tramp-unload-file-name-handlers)
           body ...))))

    ;;------------------------------------------------------------------
    ;; Skeleton macros for file name handler functions (`tramp.el:3719')
    ;;
    ;; These are `defmacro`s in Emacs.  A Scheme macro receives the
    ;; caller's syntax; the identifiers the backend's BODY has to see
    ;; (`v', `method', `user', `domain', `host', `port', `localname',
    ;; `hop' and the macro's own local variables) are created with the
    ;; caller's lexical context, the same thing `with-parsed-tramp-file-
    ;; name' does.  Template-introduced names resolve in this library.
    ;;--------------------------------------------------------------

    (eval-when (expand load eval)
      ;; The skeleton macros' transformers call these while this file and
      ;; its importers are being expanded, before ordinary definitions run.
      (define (%tramp-nonnil? x)
      ;; Emacs's `(not (null X))': `#f' and `()' are nil; anything else
      ;; is non-nil.
      (and x (not (null? x)) #t))

    (define (%tramp-nil? x)
      ;; Emacs's `(null X)': true for both of this tree's nils.
      (or (not x) (null? x)))

    (define (%tramp-skel-id ctx name)
      (datum->syntax ctx name))

    (define (%tramp-skel-ids ctx names)
      (map (lambda (name) (datum->syntax ctx name)) names))

    (define (%tramp-syntax-list stx)
      ;; Syntax LIST as a Scheme list of syntax objects.  Guile has
      ;; `syntax->list' but does not export it from `(guile)'.
      (let loop ((s stx) (out '()))
        (syntax-case s ()
          (() (reverse out))
          ((a . d) (loop (syntax d) (cons (syntax a) out)))
          (_ (reverse out)))))

    (define (%tramp-skeleton-parts stx required optional)
      ;; Split the arguments of a skeleton macro into
      ;; `(REQUIRED OPTIONAL BODY)'.  Missing optional arguments are the
      ;; datum `#f', as nil is for Emacs's optional macro parameters.
      (syntax-case stx ()
        ((_ . args)
         (let* ((items (%tramp-syntax-list (syntax args)))
                (n (+ required optional)))
           (let loop ((i 0) (rest items) (req '()) (opt '()))
             (cond
              ((< i required)
               (if (pair? rest)
                   (loop (+ i 1) (cdr rest) (cons (car rest) req) opt)
                   (error "too few arguments to TRAMP skeleton macro")))
              ((< i n)
               (if (pair? rest)
                   (loop (+ i 1) (cdr rest) req (cons (car rest) opt))
                   (loop (+ i 1) '() req
                         (cons (datum->syntax stx #f) opt))))
              (else
               (list (reverse req) (reverse opt) rest))))))))

    (define (%tramp-parsed-ids ctx)
      ;; The identifiers `with-parsed-tramp-file-name` introduces, made
      ;; with CTX's lexical context (CTX is a caller syntax object).
      (let ((make (lambda (name) (datum->syntax ctx name))))
        (list (make 'v) (make 'method) (make 'user) (make 'domain)
              (make 'host) (make 'port) (make 'localname) (make 'hop))))

    (define (%tramp-parsed-let ids filename-expr body-forms)
      ;; The `let*` of `with-parsed-tramp-file-name` with nil VAR:
      ;; IDS are the identifiers from `%tramp-parsed-ids', and
      ;; FILENAME-EXPR is the file name expression to dissect.
      (let ((v-id (list-ref ids 0))
            (method-id (list-ref ids 1))
            (user-id (list-ref ids 2))
            (domain-id (list-ref ids 3))
            (host-id (list-ref ids 4))
            (port-id (list-ref ids 5))
            (localname-id (list-ref ids 6))
            (hop-id (list-ref ids 7)))
        #`(let* ((#,v-id (tramp-dissect-file-name #,filename-expr))
                 (#,method-id (tramp-file-name-method #,v-id))
                 (#,user-id (tramp-file-name-user #,v-id))
                 (#,domain-id (tramp-file-name-domain #,v-id))
                 (#,host-id (tramp-file-name-host #,v-id))
                 (#,port-id (tramp-file-name-port #,v-id))
                 (#,localname-id (tramp-file-name-localname #,v-id))
                 (#,hop-id (tramp-file-name-hop #,v-id)))
            #,@body-forms))))

    (define *tramp-tolerate-tilde* (make-parameter #f))
    ;; ^ GNU Emacs's `tramp-tolerate-tilde` (`tramp.el:4360'): a defvar
    ;;   let-bound by backends, so a parameter here.

    (define *tramp-sh-file-name-handler-p-function*
      (make-parameter (lambda (vec) #f)))
    ;; ^ `tramp-sh-file-name-handler-p` is `tramp-sh.el:3720`'s; this is
    ;;   the seam until that library is ported.

    (define (tramp-sh-file-name-handler-p vec)
      "Whether VEC belongs to a shell-like Tramp backend."
      ((*tramp-sh-file-name-handler-p-function*) vec))

    ;; `tramp-sh.el' and `tramp-adb.el' helpers the common
    ;; `tramp-handle-make-process' calls; seams until those backends are
    ;; ported.
    (define *tramp-get-remote-path-function*
      (make-parameter (lambda (vec) #f)))
    (define (tramp-get-remote-path vec)
      ((*tramp-get-remote-path-function*) vec))

    (define *tramp-get-remote-pipe-buf-function*
      (make-parameter
       (lambda (vec) (error "tramp-get-remote-pipe-buf: tramp-sh is not ported"))))
    (define (tramp-get-remote-pipe-buf vec)
      ((*tramp-get-remote-pipe-buf-function*) vec))

    (define *tramp-ssh-or-plink-options-function*
      (make-parameter
       (lambda (vec)
         (error "tramp-ssh-or-plink-options: tramp-sh is not ported"))))
    (define (tramp-ssh-or-plink-options vec)
      ((*tramp-ssh-or-plink-options-function*) vec))

    (define *tramp-adb-file-name-p-function*
      (make-parameter (lambda (vec) #f)))
    (define (tramp-adb-file-name-p vec)
      ((*tramp-adb-file-name-p-function*) vec))

    (define *tramp-adb-get-device-function*
      (make-parameter
       (lambda (vec) (error "tramp-adb-get-device: tramp-adb is not ported"))))
    (define (tramp-adb-get-device vec)
      ((*tramp-adb-get-device-function*) vec))

    (define-syntax tramp-skeleton-copy-directory
      ;; GNU Emacs's `tramp-skeleton-copy-directory` (`tramp.el:3721').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 2 3))
               (req (car parts)) (body (list-ref parts 2))
               (directory (list-ref req 0))
               (newname (list-ref req 1))
               (ids (%tramp-parsed-ids newname))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          #`(begin
              (unless (file-exists-p #,directory)
                (tramp-error (tramp-dissect-file-name #,directory)
                             'file-missing #,directory))
              #,@body
              (if (tramp-tramp-file-p #,newname)
                  #,(%tramp-parsed-let
                     ids #`(expand-file-name #,newname)
                     (list #`(tramp-flush-file-properties
                              #,v-id #,localname-id)))
                  #f)))))

    (define-syntax tramp-skeleton-delete-directory
      ;; GNU Emacs's `tramp-skeleton-delete-directory` (`tramp.el:3740').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 3 0))
               (req (car parts)) (body (list-ref parts 2))
               (directory (list-ref req 0))
               (recursive (list-ref req 1))
               (trash (list-ref req 2))
               (ids (%tramp-parsed-ids directory))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          (%tramp-parsed-let
           ids #`(expand-file-name #,directory)
           (list
            #`(parameterize
                ((*delete-by-moving-to-trash*
                  (and (%tramp-nonnil? (*delete-by-moving-to-trash*))
                       (not (%tramp-nonnil?
                             (*remote-file-name-inhibit-delete-by-moving-to-trash*))))))
                (tramp-barf-if-file-missing #,v-id #,directory
                  (if (and (%tramp-nonnil? (*delete-by-moving-to-trash*))
                           (%tramp-nonnil? #,trash))
                      (if (not (or (%tramp-nonnil? #,recursive)
                                   (directory-empty-p #,directory)))
                          (tramp-error
                           #,v-id 'file-error
                           "Directory is not empty, not moving to trash")
                          (move-file-to-trash #,directory))
                      (begin #,@body)))
                (tramp-flush-directory-properties #,v-id #,localname-id)))))))

    (define-syntax tramp-skeleton-delete-file
      ;; GNU Emacs's `tramp-skeleton-delete-file` (`tramp.el:3761').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 1))
               (req (car parts)) (opt (cadr parts)) (body (list-ref parts 2))
               (filename (list-ref req 0))
               (trash (list-ref opt 0))
               (ids (%tramp-parsed-ids filename))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          (%tramp-parsed-let
           ids #`(expand-file-name #,filename)
           (list
            #`(parameterize
                ((*delete-by-moving-to-trash*
                  (and (%tramp-nonnil? (*delete-by-moving-to-trash*))
                       (not (%tramp-nonnil?
                             (*remote-file-name-inhibit-delete-by-moving-to-trash*))))))
                (ignore-errors
                  (if (and (%tramp-nonnil? (*delete-by-moving-to-trash*))
                           (%tramp-nonnil? #,trash))
                      (move-file-to-trash #,filename)
                      (begin #,@body)))
                (tramp-flush-file-properties #,v-id #,localname-id)))))))

    (define-syntax tramp-skeleton-directory-files
      ;; GNU Emacs's `tramp-skeleton-directory-files` (`tramp.el:3777').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 4))
               (req (car parts)) (opt (cadr parts)) (body (list-ref parts 2))
               (directory (list-ref req 0))
               (full (list-ref opt 0))
               (match (list-ref opt 1))
               (nosort (list-ref opt 2))
               (count (list-ref opt 3))
               (ids (%tramp-parsed-ids directory))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          (%tramp-parsed-let
           ids #`(expand-file-name #,directory)
           (list
            #`(tramp-barf-if-file-missing
                #,v-id #,directory
                (if (not (file-directory-p #,directory))
                    (error "peculiar error")
                    (begin
                      (set! #,directory
                            (file-name-as-directory
                             (expand-file-name #,directory)))
                      (parameterize ((*tramp-fnac-add-trailing-slash* #f))
                        (let* ((temp
                                (with-tramp-file-property
                                    #,v-id #,localname-id "directory-files"
                                  #,@body))
                               (result '()))
                          (let loop ((rest temp))
                            (when (pair? rest)
                              (let* ((item (directory-file-name (car rest)))
                                     (keep (or (%tramp-nil? #,match)
                                               (string-match-p #,match item))))
                                (when keep
                                  (set! result
                                        (cons (if (%tramp-nonnil? #,full)
                                                  (concat #,directory item)
                                                  item)
                                              result)))
                                (loop (cdr rest)))))
                          (unless (%tramp-nonnil? #,nosort)
                            (set! result (sort result string<)))
                          (when (and (natnump #,count) (> #,count 0))
                            (set! result (ntake #,count result)))
                          result))))))))))

    (define-syntax tramp-skeleton-directory-files-and-attributes
      ;; GNU Emacs's `tramp-skeleton-directory-files-and-attributes`
      ;; (`tramp.el:3804').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 5))
               (req (car parts)) (opt (cadr parts)) (body (list-ref parts 2))
               (directory (list-ref req 0))
               (full (list-ref opt 0))
               (match (list-ref opt 1))
               (nosort (list-ref opt 2))
               (id-format (list-ref opt 3))
               (count (list-ref opt 4))
               (ids (%tramp-parsed-ids directory))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          (%tramp-parsed-let
           ids #`(expand-file-name #,directory)
           (list
            #`(tramp-barf-if-file-missing
                #,v-id #,directory
                (if (not (file-directory-p #,directory))
                    (error "peculiar error")
                    (let* ((temp
                            (copy-tree
                             (mapcar
                              (lambda (x)
                                (cons
                                 (car x)
                                 (tramp-convert-file-attributes
                                  #,v-id
                                  (expand-file-name (car x) #,localname-id)
                                  #,id-format (cdr x))))
                              (with-tramp-file-property
                                  #,v-id #,localname-id
                                  "directory-files-and-attributes"
                                #,@body))))
                           (result '()))
                      (let loop ((rest temp))
                        (when (pair? rest)
                          (let ((item (car rest)))
                            (when (or (%tramp-nil? #,match)
                                      (string-match-p #,match (car item)))
                              (when (%tramp-nonnil? #,full)
                                (set-car! item
                                          (expand-file-name (car item)
                                                            #,directory)))
                              (set! result (cons item result)))
                            (loop (cdr rest)))))
                      (unless (%tramp-nonnil? #,nosort)
                        (set! result
                              (sort result
                                    (lambda (x y) (string< (car x) (car y))))))
                      (when (and (natnump #,count) (> #,count 0))
                        (set! result (ntake #,count result)))
                      (or result
                          (tramp-handle-directory-files-and-attributes
                           #,directory #,full #,match #,nosort
                           #,id-format #,count))))))))))

    (define-syntax tramp-skeleton-expand-file-name
      ;; GNU Emacs's `tramp-skeleton-expand-file-name` (`tramp.el:3847').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 1))
               (req (car parts)) (opt (cadr parts)) (body (list-ref parts 2))
               (name (list-ref req 0))
               (dir (list-ref opt 0))
               (ctx name)
               (name-id (datum->syntax ctx 'name))
               (dir-id (datum->syntax ctx 'dir))
               (ids (%tramp-parsed-ids ctx))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          #`(let ((#,dir-id #,dir)
                  (#,name-id #,name))
              ;; If DIR is not given, use `default-directory' or "/".
              (set! #,dir-id (or #,dir-id (default-directory) "/"))
              ;; Handle empty NAME.
              (when (string-empty-p #,name-id)
                (set! #,name-id "."))
              ;; On MS Windows, some special file names are not returned
              ;; properly by `file-name-absolute-p'.  If `tramp-syntax' is
              ;; `simplified', there could be the false positive "/:".
              (if (or (and (eq? system-type 'windows-nt)
                           (string-match-p
                            (rx bol (or (seq alpha ":")
                                        (seq (literal (or null-device "")) eol)))
                            #,name-id))
                      (and (not (tramp-tramp-file-p #,name-id))
                           (not (tramp-tramp-file-p #,dir-id))))
                  (tramp-run-real-handler 'expand-file-name
                                          (list #,name-id #,dir-id))
                  ;; Unless NAME is absolute, concat DIR and NAME.
                  (begin
                    (unless (file-name-absolute-p #,name-id)
                      (set! #,name-id
                            (file-name-concat #,dir-id #,name-id)))
                    ;; Dissect NAME.
                    #,(%tramp-parsed-let
                       ids name-id
                       (list
                        #`(if (not (tramp-connectable-p #,v-id))
                              (tramp-drop-volume-letter
                               (tramp-run-real-handler
                                'expand-file-name (list #,name-id)))
                              (begin
                                ;; Tilde expansion shall be possible also
                                ;; for quoted localname.
                                (when (string-prefix-p
                                       "~" (file-name-unquote #,localname-id))
                                  (set! #,localname-id
                                        (file-name-unquote #,localname-id)))
                                ;; Use tilde for relative localname.
                                (when (tramp-sh-file-name-handler-p #,v-id)
                                  (unless (string-match-p
                                           (rx bos (any "/~")) #,localname-id)
                                    (set! #,localname-id
                                          (concat "~/" #,localname-id))))
                                ;; This does tilde expansion.
                                #,@body
                                ;; Tilde expansion is not possible.
                                (when (and (not (*tramp-tolerate-tilde*))
                                           (string-prefix-p
                                            "~" #,localname-id))
                                  (tramp-error
                                   #,v-id 'file-error
                                   "Cannot expand tilde in file `%s'" #,name-id))
                                ;; Add leading "/" if needed.
                                (unless (string-match-p
                                         (rx bos (any "/~")) #,localname-id)
                                  (set! #,localname-id
                                        (concat "/" #,localname-id)))
                                ;; There might be a double slash.  Remove it.
                                (let loop ()
                                  (when (string-match "//" #,localname-id)
                                    (set! #,localname-id
                                          (replace-match "/" #t #t #,localname-id))
                                    (loop)))
                                ;; Do not keep "/..".
                                (when (string-match-p
                                       (rx bos "/" (** 1 2 ".") eos)
                                       #,localname-id)
                                  (set! #,localname-id "/"))
                                ;; Do normal `expand-file-name', unless
                                ;; there are tilde characters in the name.
                                (call-with-buffer-local
                                 'default-directory
                                 tramp-compat-temporary-file-directory
                                 (lambda ()
                                   (tramp-make-tramp-file-name
                                    #,v-id
                                    (tramp-drop-volume-letter
                                     (if (string-prefix-p
                                          "~" #,localname-id)
                                         #,localname-id
                                         (tramp-run-real-handler
                                          'expand-file-name
                                          (list #,localname-id)))))))))))))))))

    (define-custom *tramp-use-file-attributes* #t
      "Whether to use \"file-attributes\" connection property for check.
This is relevant for read, write, and execute permissions.  On some file
systems using NFS4_ACL, the permission string as returned from `stat' or
`ls', is not sufficient to provide more fine-grained information.
This variable is intended as connection-local variable."
      :version "30.1"
      :type 'boolean)
    ;; ^ GNU Emacs's `tramp-use-file-attributes` (`tramp.el:3914').

    (define (tramp-use-file-attributes vec)
      "Whether to use \"file-attributes\" file property for check."
      (and (with-current-buffer (tramp-get-connection-buffer vec)
             (let ((buf (current-buffer)))
               (cond ((local-variable-p 'tramp-use-file-attributes buf)
                      (buffer-local-value buf 'tramp-use-file-attributes #f))
                     ((local-variable-p '*tramp-use-file-attributes* buf)
                      (buffer-local-value buf '*tramp-use-file-attributes* #f))
                     (else (*tramp-use-file-attributes*)))))
           (tramp-file-property-p
            vec (tramp-file-name-localname vec) "file-attributes")))

    (define-syntax tramp-skeleton-file-exists-p
      ;; GNU Emacs's `tramp-skeleton-file-exists-p` (`tramp.el:3932').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 0))
               (req (car parts)) (body (list-ref parts 2))
               (filename (list-ref req 0))
               (ids (%tramp-parsed-ids filename))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          #`(or (and (%tramp-nonnil? (*minibuffer-completing-file-name*))
                     (file-name-absolute-p #,filename)
                     (tramp-string-empty-or-nil-p
                      (tramp-file-name-localname
                       (tramp-dissect-file-name #,filename))))
                 ;; We don't want to run it when `non-essential' is t, or
                 ;; there is no connection process yet.
                 (if (tramp-connectable-p #,filename)
                     #,(%tramp-parsed-let
                        ids #`(expand-file-name #,filename)
                        (list
                         #`(with-tramp-file-property
                               #,v-id #,localname-id "file-exists-p"
                             (cond
                              ;; Examine `file-attributes' cache to see if
                              ;; request can be satisfied without remote
                              ;; operation.
                              ((let ((p (tramp-file-property-p
                                         #,v-id #,localname-id
                                         "file-attributes")))
                                 (if (not (%tramp-nonnil? p))
                                     #f
                                     (let ((fa (tramp-get-file-property
                                                #,v-id #,localname-id
                                                "file-attributes")))
                                       (if (%tramp-nonnil? fa)
                                           (not (stringp
                                                 (if (pair? fa) (car fa) #f)))
                                           #f))))
                               #f)
                              ;; Symlink to a non-existing target counts as
                              ;; nil.  Protect against cyclic symbolic links.
                              ((file-symlink-p #,filename)
                               (ignore-errors
                                 (file-exists-p (file-truename #,filename))))
                              (else #,@body)))))
                     #f)))))

    (define-syntax tramp-skeleton-file-local-copy
      ;; GNU Emacs's `tramp-skeleton-file-local-copy` (`tramp.el:3960').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 0))
               (req (car parts)) (body (list-ref parts 2))
               (filename (list-ref req 0))
               (tmpfile-id (datum->syntax filename 'tmpfile))
               (ids (%tramp-parsed-ids filename))
               (v-id (list-ref ids 0)))
          (%tramp-parsed-let
           ids #`(file-truename #,filename)
           (list
            #`(tramp-barf-if-file-missing
                #,v-id #,filename
                (or (let ((#,tmpfile-id
                           (tramp-compat-make-temp-file #,filename)))
                      #,@body
                      (run-hooks 'tramp-handle-file-local-copy-hook)
                      #,tmpfile-id)
                    ;; Trigger the `file-missing' error.
                    (error "peculiar error"))))))))

    (define-syntax tramp-skeleton-file-truename
      ;; GNU Emacs's `tramp-skeleton-file-truename` (`tramp.el:3975').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 0))
               (req (car parts)) (body (list-ref parts 2))
               (filename (list-ref req 0))
               (ids (%tramp-parsed-ids filename))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          #`(funcall
             (if (directory-name-p #,filename)
                 file-name-as-directory identity)
             (funcall
              (if (file-name-quoted-p #,filename)
                  file-name-quote identity)
              #,(%tramp-parsed-let
                 ids #`(file-name-unquote (expand-file-name #,filename))
                 (list
                  #`(tramp-make-tramp-file-name
                     #,v-id
                     (with-tramp-file-property
                         #,v-id #,localname-id "file-truename"
                       (let ((result (begin #,@body)))
                         ;; Detect cycle.
                         (when (and (file-symlink-p #,filename)
                                    (string-equal result #,localname-id))
                           (tramp-error
                            #,v-id 'file-error
                            "Apparent cycle of symbolic links for %s"
                            #,filename))
                         ;; If the resulting localname looks remote, we
                         ;; must quote it for security reasons.
                         (when (tramp-tramp-file-p result)
                           (set! result (file-name-quote result 'top)))
                         ;; Remove possible trailing slash.
                         (directory-file-name result)))))))))))

    (define-syntax tramp-skeleton-make-directory
      ;; GNU Emacs's `tramp-skeleton-make-directory` (`tramp.el:4005').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 1))
               (req (car parts)) (opt (cadr parts)) (body (list-ref parts 2))
               (dir (list-ref req 0))
               (parents (list-ref opt 0))
               (ctx dir)
               (dir-id (datum->syntax ctx 'dir))
               (par-id (datum->syntax ctx 'par))
               (ids (%tramp-parsed-ids ctx))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          #`(let* ((#,dir-id
                    (directory-file-name (expand-file-name #,dir)))
                   (#,par-id (file-name-directory #,dir-id)))
              #,(%tramp-parsed-let
                 ids dir-id
                 (list
                  #`(begin
                      (when (and (%tramp-nil? #,parents)
                                 (file-exists-p #,dir-id))
                        (tramp-error #,v-id 'file-already-exists #,dir-id))
                      ;; Make missing directory parts.
                      (when (%tramp-nonnil? #,parents)
                        (unless (file-directory-p #,par-id)
                          (make-directory #,par-id #,parents)))
                      ;; Just do it.
                      (if (file-exists-p #,dir-id)
                          #t
                          (begin
                            (tramp-flush-file-properties
                             #,v-id #,localname-id)
                            #,@body
                            #f)))))))))

    (define-syntax tramp-skeleton-make-process
      ;; GNU Emacs's `tramp-skeleton-make-process` (`tramp.el:4024').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 3 0))
               (req (car parts)) (body (list-ref parts 2))
               (args (list-ref req 0))
               (null-command (list-ref req 1))
               (stderr-file (list-ref req 2))
               (ctx args)
               (name-id (datum->syntax ctx 'name))
               (buffer-id (datum->syntax ctx 'buffer))
               (command-id (datum->syntax ctx 'command))
               (coding-id (datum->syntax ctx 'coding))
               (noquery-id (datum->syntax ctx 'noquery))
               (connection-type-id (datum->syntax ctx 'connection-type))
               (filter-id (datum->syntax ctx 'filter))
               (sentinel-id (datum->syntax ctx 'sentinel))
               (stderr-id (datum->syntax ctx 'stderr))
               (orig-command-id (datum->syntax ctx 'orig-command))
               (ids (%tramp-parsed-ids (datum->syntax ctx 'default-directory)))
               (v-id (list-ref ids 0)))
          #`(if (%tramp-nonnil? #,args)
                #,(%tramp-parsed-let
                 ids #`(expand-file-name (default-directory))
                 (list
                  #`(let ((#,name-id (plist-get #,args ':name))
                           (#,buffer-id (plist-get #,args ':buffer))
                           (#,command-id (plist-get #,args ':command))
                           (#,coding-id (plist-get #,args ':coding))
                           (#,noquery-id (plist-get #,args ':noquery))
                           (#,connection-type-id
                            (or (plist-get #,args ':connection-type)
                                (*process-connection-type*)))
                           (#,filter-id (plist-get #,args ':filter))
                           (#,sentinel-id (plist-get #,args ':sentinel))
                           (#,stderr-id (plist-get #,args ':stderr)))
                      (unless (stringp #,name-id)
                        (error "Wrong type argument: stringp, ~s" #,name-id))
                      (unless (or (bufferp #,buffer-id)
                                  (string-or-null-p #,buffer-id))
                        (error "Wrong type argument: bufferp, ~s" #,buffer-id))
                      (unless (or (pair? #,command-id)
                                  (and (%tramp-nonnil? #,null-command)
                                       (%tramp-nil? #,command-id)))
                        (error "Wrong type argument: consp, ~s" #,command-id))
                      (for-each
                       (lambda (arg)
                         (unless (stringp arg)
                           (error "Wrong type argument: stringp, ~s" arg)))
                       (or #,command-id '()))
                      (unless (or (%tramp-nil? #,coding-id)
                                  (and (symbolp #,coding-id)
                                       (memq #,coding-id (coding-system-list)))
                                  (and (pair? #,coding-id)
                                       (memq (car #,coding-id)
                                             (coding-system-list))
                                       (memq (cdr #,coding-id)
                                             (coding-system-list))))
                        (error "Wrong type argument: symbolp, ~s" #,coding-id))
                      (when (eq? #,connection-type-id #t)
                        (set! #,connection-type-id 'pty))
                      (unless (or (and (pair? #,connection-type-id)
                                       (memq (car #,connection-type-id)
                                             '(#f pipe pty))
                                       (memq (cdr #,connection-type-id)
                                             '(#f pipe pty)))
                                  (memq #,connection-type-id '(#f pipe pty)))
                        (error "Wrong type argument: symbolp, ~s"
                               #,connection-type-id))
                      (unless (or (%tramp-nil? #,filter-id)
                                  (eq? #,filter-id #t)
                                  (functionp #,filter-id))
                        (error "Wrong type argument: functionp, ~s"
                               #,filter-id))
                      (unless (or (%tramp-nil? #,sentinel-id)
                                  (functionp #,sentinel-id))
                        (error "Wrong type argument: functionp, ~s"
                               #,sentinel-id))
                      (unless (or (%tramp-nil? #,stderr-id)
                                  (bufferp #,stderr-id)
                                  (and (%tramp-nonnil? #,stderr-file)
                                       (stringp #,stderr-id)))
                        (error "Wrong type argument: bufferp, ~s" #,stderr-id))
                      (when (and (stringp #,stderr-id)
                                 (not (tramp-equal-remote
                                       (default-directory) #,stderr-id)))
                        (error "Wrong stderr: ~a" #,stderr-id))
                      (let ((#,name-id
                             (tramp-get-unique-process-name #,name-id))
                            (#,buffer-id
                             (if (%tramp-nonnil? #,buffer-id)
                                 (get-buffer-create #,buffer-id)
                                 ;; BUFFER can be nil.  We use a temporary
                                 ;; buffer.
                                 (generate-new-buffer tramp-temp-buffer-name)))
                            (#,orig-command-id #,command-id))
                        #,@body))
                  ))
                #f))))

    (define-syntax tramp-skeleton-make-symbolic-link
      ;; GNU Emacs's `tramp-skeleton-make-symbolic-link`
      ;; (`tramp.el:4084').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 2 1))
               (req (car parts)) (opt (cadr parts)) (body (list-ref parts 2))
               (target (list-ref req 0))
               (linkname (list-ref req 1))
               (ok-if-already-exists (list-ref opt 0))
               (ids (%tramp-parsed-ids linkname))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          (%tramp-parsed-let
           ids #`(expand-file-name #,linkname)
           (list
            #`(begin
                ;; If TARGET is a Tramp name, use just the localname
                ;; component.  Don't check for a proper method.
                (parameterize ((*non-essential* #t))
                  (when (and (tramp-tramp-file-p #,target)
                             (tramp-file-name-equal-p
                              #,v-id (tramp-dissect-file-name #,target)))
                    (set! #,target
                          (tramp-file-local-name
                           (expand-file-name #,target))))
                  ;; There could be a cyclic link.
                  (tramp-flush-file-properties
                   #,v-id
                   (tramp-drop-volume-letter
                    (expand-file-name
                     #,target
                     (tramp-file-local-name (default-directory))))))
                ;; If TARGET is still remote, quote it.
                (if (tramp-tramp-file-p #,target)
                    (make-symbolic-link
                     (file-name-quote #,target 'top)
                     #,linkname #,ok-if-already-exists)
                    (begin
                      ;; Do the 'confirm if exists' thing.
                      (when (file-exists-p #,linkname)
                        ;; What to do?
                        (if (or (%tramp-nil? #,ok-if-already-exists)
                                (and (number? #,ok-if-already-exists)
                                     (not (yes-or-no-p
                                           (format
                                            "File %s already exists; make it a link anyway?"
                                            #,localname-id)))))
                            (tramp-error
                             #,v-id 'file-already-exists #,localname-id)
                            (delete-file #,linkname)))
                      ;; We must also flush the cache of the directory,
                      ;; because `file-attributes' reads values from there.
                      (tramp-flush-file-properties #,v-id #,localname-id)
                      #,@body))))))))

    (define-syntax tramp-skeleton-process-file
      ;; GNU Emacs's `tramp-skeleton-process-file` (`tramp.el:4129').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 4))
               (req (car parts)) (opt (cadr parts)) (body (list-ref parts 2))
               (_program (list-ref req 0))
               (infile (list-ref opt 0))
               (destination (list-ref opt 1))
               (ctx infile)
               (command-id (datum->syntax ctx 'command))
               (input-id (datum->syntax ctx 'input))
               (tmpinput-id (datum->syntax ctx 'tmpinput))
               (stderr-id (datum->syntax ctx 'stderr))
               (tmpstderr-id (datum->syntax ctx 'tmpstderr))
               (outbuf-id (datum->syntax ctx 'outbuf))
               (ret-id (datum->syntax ctx 'ret))
               (ids (%tramp-parsed-ids (datum->syntax ctx 'default-directory)))
               (v-id (list-ref ids 0)))
          (%tramp-parsed-let
           ids #`(expand-file-name (default-directory))
           (list
            #`(begin
                ;; The implementation is not complete yet.
                (when (and (number? #,destination)
                           (zerop #,destination))
                  (tramp-error
                   #,v-id 'remote-file-error
                   "Implementation does not handle immediate return"))
                (let ((#,command-id #f) (#,input-id #f) (#,tmpinput-id #f)
                      (#,stderr-id #f) (#,tmpstderr-id #f)
                      (#,outbuf-id #f) (#,ret-id #f))
                  ;; Determine input.
                  (if (%tramp-nil? #,infile)
                      (set! #,input-id (tramp-get-remote-null-device #,v-id))
                      (begin
                        (set! #,infile
                              (file-name-unquote (expand-file-name #,infile)))
                        (if (tramp-equal-remote (default-directory) #,infile)
                            ;; INFILE is on the same remote host.
                            (set! #,input-id
                                  (tramp-unquote-file-local-name #,infile))
                            ;; INFILE must be copied to remote host.
                            (begin
                              (set! #,input-id
                                    (tramp-make-tramp-temp-file #,v-id))
                              (set! #,tmpinput-id
                                    (tramp-make-tramp-file-name
                                     #,v-id #,input-id))
                              (copy-file #,infile #,tmpinput-id #t)))))
                  ;; Determine output.
                  (cond
                   ;; Just a buffer.
                   ((bufferp #,destination)
                    (set! #,outbuf-id #,destination))
                   ;; A buffer name.
                   ((stringp #,destination)
                    (set! #,outbuf-id
                          (get-buffer-create #,destination)))
                   ;; (REAL-DESTINATION ERROR-DESTINATION)
                   ((pair? #,destination)
                    ;; output.
                    (cond
                     ((bufferp (car #,destination))
                      (set! #,outbuf-id (car #,destination)))
                     ((stringp (car #,destination))
                      (set! #,outbuf-id
                            (get-buffer-create (car #,destination))))
                     ((%tramp-nonnil? (car #,destination))
                      (set! #,outbuf-id (current-buffer))))
                    ;; stderr.
                    (cond
                     ((stringp (if (pair? (cdr #,destination))
                                   (car (cdr #,destination)) #f))
                      (set-car! (cdr #,destination)
                                (expand-file-name
                                 (car (cdr #,destination))))
                      (if (tramp-equal-remote
                           (default-directory) (car (cdr #,destination)))
                          ;; stderr is on the same remote host.
                          (set! #,stderr-id
                                (tramp-unquote-file-local-name
                                 (car (cdr #,destination))))
                          ;; stderr must be copied to remote host.  The
                          ;; temporary file will be deleted after execution.
                          (begin
                            (set! #,stderr-id
                                  (tramp-make-tramp-temp-file #,v-id))
                            (set! #,tmpstderr-id
                                  (tramp-make-tramp-file-name
                                   #,v-id #,stderr-id)))))
                     ;; stderr to be discarded.
                     ((%tramp-nil?
                       (if (pair? (cdr #,destination))
                           (car (cdr #,destination)) #f))
                      (set! #,stderr-id
                            (tramp-get-remote-null-device #,v-id)))
                     ((eq? (if (pair? (cdr #,destination))
                               (car (cdr #,destination)) #f)
                           tramp-cache-undefined)
                      ;; stderr is not implemented.
                      (tramp-warning #,v-id "%s" "STDERR not supported"))))
                   ;; t
                   ((%tramp-nonnil? #,destination)
                    (set! #,outbuf-id (current-buffer))))
                  #,@body
                  ;; Provide error file.
                  (when #,tmpstderr-id
                    (rename-file #,tmpstderr-id
                                 (car (cdr #,destination)) #t))
                  ;; Cleanup.  We remove all file cache values for the
                  ;; connection, because the remote process could have
                  ;; changed them.
                  (when #,tmpinput-id (delete-file #,tmpinput-id))
                  (when (*process-file-side-effects*)
                    (tramp-flush-directory-properties #,v-id "/"))
                  ;; Return exit status.
                  (if (equal? #,ret-id -1)
                      (keyboard-quit)
                      #,ret-id))))))))

    (define-custom *tramp-inhibit-errors-if-setting-file-attributes-fail* #f
      "Whether to warn only if `tramp-*-set-file-{modes,times,uid-gid}' fails."
      :version "30.1"
      :type 'boolean)
    ;; ^ GNU Emacs's `tramp-inhibit-errors-if-setting-file-attributes-fail`
    ;; (`tramp.el:4208').

    (define-syntax tramp-skeleton-set-file-modes-times-uid-gid
      ;; GNU Emacs's `tramp-skeleton-set-file-modes-times-uid-gid`
      ;; (`tramp.el:4215').
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 1 0))
               (req (car parts)) (body (list-ref parts 2))
               (filename (list-ref req 0))
               (ids (%tramp-parsed-ids filename))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          (%tramp-parsed-let
           ids #`(expand-file-name #,filename)
           (list
            #`(tramp-barf-if-file-missing
                #,v-id #,filename
                (if (not (file-exists-p #,filename))
                    (error "peculiar error")
                    (begin
                      (with-tramp-saved-file-properties
                          #,v-id #,localname-id
                          '("file-directory-p" "file-exists-p"
                            "file-symlink-p" "file-truename")
                        (tramp-flush-file-properties
                         #,v-id #,localname-id))
                      (guard (err
                              (else
                               (if (*tramp-inhibit-errors-if-setting-file-attributes-fail*)
                                   (display-warning
                                    'tramp (error-message-string err))
                                   (raise err))))
                        #,@body)))))))))

    (define-syntax tramp-skeleton-write-region
      ;; GNU Emacs's `tramp-skeleton-write-region` (`tramp.el:4239').
      ;;
      ;; The primitive locks (`file-locked-p', `lock-file',
      ;; `unlock-file') and the extended-attributes pair are not ported
      ;; yet; the generated code names them as Emacs's does, and they
      ;; are added with those primitives.
      (lambda (stx)
        (let* ((parts (%tramp-skeleton-parts stx 7 0))
               (req (car parts)) (body (list-ref parts 2))
               (start (list-ref req 0))
               (end (list-ref req 1))
               (filename (list-ref req 2))
               (append (list-ref req 3))
               (visit (list-ref req 4))
               (lockname (list-ref req 5))
               (mustbenew (list-ref req 6))
               (ctx filename)
               (filename-id (datum->syntax ctx 'filename))
               (lockname-id (datum->syntax ctx 'lockname))
               (handler-id (datum->syntax ctx 'handler))
               (coding-system-used-id (datum->syntax ctx 'coding-system-used))
               (file-locked-id (datum->syntax ctx 'file-locked))
               (uid-id (datum->syntax ctx 'uid))
               (gid-id (datum->syntax ctx 'gid))
               (attributes-id (datum->syntax ctx 'attributes))
               (curbuf-id (datum->syntax ctx 'curbuf))
               (need-chown-id (datum->syntax ctx 'need-chown))
               (ids (%tramp-parsed-ids ctx))
               (v-id (list-ref ids 0))
               (localname-id (list-ref ids 6)))
          #`(let* ((#,filename-id (expand-file-name #,filename))
                   (#,lockname-id
                    (file-truename (or #,lockname #,filename-id)))
                   (#,handler-id
                    (and (stringp #,visit)
                         (parameterize
                             ((*inhibit-file-name-handlers*
                               (cons tramp-file-name-handler
                                     (cons 'tramp-crypt-file-name-handler
                                           (or (*inhibit-file-name-handlers*)
                                               '()))))
                              (*inhibit-file-name-operation* 'write-region))
                           (find-file-name-handler #,visit 'write-region))))
                   ;; We use this to save the value of
                   ;; `last-coding-system-used' after writing the tmp file.
                   (#,coding-system-used-id #f))
              #,(%tramp-parsed-let
                 ids filename-id
                 (list
                  #`(if #,handler-id
                        (begin
                          (tramp-message
                           #,v-id 5
                           "Calling handler `%s' for visiting `%s'"
                           #,handler-id #,visit)
                          (#,handler-id 'write-region
                                        #,start #,end #,filename-id #,append
                                        #,visit #,lockname-id #,mustbenew))
                        (begin
                          (when (and (%tramp-nonnil? #,mustbenew)
                                     (file-exists-p #,filename-id)
                                     (or (eq? #,mustbenew 'excl)
                                         (not (y-or-n-p
                                               (format
                                                "File %s exists; overwrite anyway?"
                                                #,filename-id)))))
                            (tramp-error
                             #,v-id 'file-already-exists #,filename-id))
                          (let ((#,file-locked-id
                                 (eq? (file-locked-p #,lockname-id) #t))
                                (#,uid-id
                                 (or (file-attribute-user-id
                                      (file-attributes #,filename-id 'integer))
                                     (tramp-get-remote-uid #,v-id 'integer)))
                                (#,gid-id
                                 (or (file-attribute-group-id
                                      (file-attributes #,filename-id 'integer))
                                     (tramp-get-remote-gid #,v-id 'integer)))
                                (#,attributes-id
                                 (file-extended-attributes #,filename-id))
                                (#,curbuf-id (current-buffer)))
                            ;; Lock file.
                            (when (and (not (auto-save-file-name-p
                                             (file-name-nondirectory
                                              #,filename-id)))
                                       (tramp-tramp-file-p #,lockname-id)
                                       (not #,file-locked-id))
                              (set! #,file-locked-id #t)
                              (lock-file #,lockname-id))
                            ;; The body.
                            (parameterize ((*last-coding-system-used* #f))
                              (let ((#,need-chown-id #t))
                                #,@body
                                ;; We must also flush the cache of the
                                ;; directory, because `file-attributes'
                                ;; reads the values from there.
                                (tramp-flush-file-properties
                                 #,v-id #,localname-id)
                                ;; Set the "file-exists-p" file property,
                                ;; because it is likely that it is needed
                                ;; shortly after `write-region'.
                                (tramp-set-file-property
                                 #,v-id #,localname-id "file-exists-p" #t)
                                ;; Set file modification time.
                                (when (or (eq? #,visit #t)
                                          (stringp #,visit))
                                  (let ((file-attr
                                         (file-attributes
                                          #,filename-id 'integer)))
                                    (when (%tramp-nonnil? file-attr)
                                      (set-visited-file-modtime
                                       (or (file-attribute-modification-time
                                            file-attr)
                                           (current-time)))
                                      (when (and (= (file-attribute-user-id
                                                     file-attr)
                                                    #,uid-id)
                                                 (= (file-attribute-group-id
                                                     file-attr)
                                                    #,gid-id))
                                        (set! #,need-chown-id #f)))))
                                ;; Set the ownership.
                                (when #,need-chown-id
                                  (tramp-set-file-uid-gid
                                   #,filename-id #,uid-id #,gid-id))
                                ;; Set extended attributes.  We ignore
                                ;; possible errors, because ACL strings or
                                ;; SELinux contexts could be incompatible.
                                (when #,attributes-id
                                  (ignore-errors
                                    (set-file-extended-attributes
                                     #,filename-id #,attributes-id)))
                                ;; Unlock file.
                                (when #,file-locked-id
                                  (unlock-file #,lockname-id))
                                ;; Sanity check.
                                (unless (equal? #,curbuf-id
                                                (current-buffer))
                                  (tramp-error
                                   #,v-id 'file-error
                                   "Buffer has changed from `%s' to `%s'"
                                   #,curbuf-id (current-buffer)))
                                (when (and (%tramp-nil? noninteractive)
                                           (or (eq? #,visit #t)
                                               (string-or-null-p #,visit)))
                                  (tramp-message
                                   #,v-id 0 "Wrote %s" #,filename-id))
                                (run-hooks 'tramp-handle-write-region-hook))))))
                        ;; Make `last-coding-system-used' have the right
                        ;; value.
                        #`(if #,coding-system-used-id
                            (*last-coding-system-used*
                             #,coding-system-used-id)
                            #f)))))))

    (define tramp-handle-file-local-copy-hook (make-parameter '()))
    ;; ^ GNU Emacs's `tramp-handle-file-local-copy-hook` (`tramp.el:4354').
    (register-hook! 'tramp-handle-file-local-copy-hook
                    (lambda (symbol) (tramp-handle-file-local-copy-hook))
                    (lambda (symbol value)
                      (tramp-handle-file-local-copy-hook value))
                    tramp-handle-file-local-copy-hook)

    (define tramp-handle-write-region-hook (make-parameter '()))
    ;; ^ GNU Emacs's `tramp-handle-write-region-hook` (`tramp.el:4357').
    (register-hook! 'tramp-handle-write-region-hook
                    (lambda (symbol) (tramp-handle-write-region-hook))
                    (lambda (symbol value)
                      (tramp-handle-write-region-hook value))
                    tramp-handle-write-region-hook)

    ;;------------------------------------------------------------------
    ;; Common file name handler functions for different backends
    ;; (`tramp.el:4352').
    ;;--------------------------------------------------------------

    (define (tramp-handle-abbreviate-file-name filename)
      "Like `abbreviate-file-name' for Tramp files."
      (parameterize ((*case-fold-search* (file-name-case-insensitive-p filename))
                     (*tramp-tolerate-tilde* #t))
        (let* ((vec (tramp-dissect-file-name filename))
               (home-dir
                (if (parameterize ((*non-essential* #t))
                      (tramp-connectable-p vec))
                    ;; If a connection has already been established, get
                    ;; the home directory.
                    (tramp-get-home-directory vec)
                    ;; Otherwise, just use the cached value.
                    (tramp-get-connection-property vec "~"))))
          (when (%tramp-nonnil? home-dir)
            (set! home-dir
                  (directory-abbrev-apply
                   (tramp-make-tramp-file-name vec home-dir))))
          ;; If any elt of `directory-abbrev-alist' matches this name,
          ;; abbreviate accordingly.
          (set! filename (directory-abbrev-apply filename))
          ;; Abbreviate home directory.
          (if (and (%tramp-nonnil? home-dir)
                   (string-match
                    (directory-abbrev-make-regexp home-dir) filename))
              (tramp-make-tramp-file-name
               vec (concat "~" (substring filename (match-beginning 1))))
              (tramp-make-tramp-file-name
               (tramp-dissect-file-name filename))))))

    (define (tramp-handle-file-user-uid)
      "Like `file-user-uid' for Tramp files."
      (let ((v (tramp-dissect-file-name (default-directory))))
        (or (tramp-get-remote-uid v 'integer)
            ;; Some handlers for `tramp-get-remote-uid' return nil if
            ;; they can't get the UID; always return -1 in this case for
            ;; consistency.
            tramp-unknown-id-integer)))

    (define (tramp-handle-file-group-gid)
      "Like `file-group-gid' for Tramp files."
      (let ((v (tramp-dissect-file-name (default-directory))))
        (or (tramp-get-remote-gid v 'integer)
            ;; Some handlers for `tramp-get-remote-gid' return nil if
            ;; they can't get the GID; always return -1 in this case for
            ;; consistency.
            tramp-unknown-id-integer)))

    (define (tramp-handle-access-file filename string)
      "Like `access-file' for Tramp files."
      (let ((timeout (*remote-file-name-access-timeout*))
            (v (tramp-dissect-file-name
                (if (file-name-absolute-p filename)
                    filename
                    (default-directory)))))
        (parameterize ((*tramp-dont-suspend-timers* #t))
          (with-tramp-timeout
              (timeout
               (unless (and (not (*non-essential*))
                            (tramp-connectable-p v))
                 ((*tramp-cleanup-connection-function*)
                  v 'keep-debug 'keep-password))
               (tramp-error
                v 'file-error
                (format "%s: Timeout %s second(s) accessing %s"
                        string timeout filename)))
            (set! filename (file-truename filename))
            (if (file-exists-p filename)
                (if (funcall
                     (if (file-directory-p filename)
                         file-accessible-directory-p
                         file-readable-p)
                     filename)
                    #f
                    (tramp-error
                     v 'permission-denied
                     (format "%s: Permission denied, %s" string filename)))
                (tramp-error
                 v 'file-missing
                 (format "%s: No such file or directory, %s"
                         string filename)))))))

    (define (tramp-handle-add-name-to-file
             filename newname . rest)
      "Like `add-name-to-file' for Tramp files."
      (let ((ok-if-already-exists (if (pair? rest) (car rest) #f)))
        (with-parsed-tramp-file-name
            (expand-file-name
             (if (tramp-tramp-file-p newname) newname filename)) #f
          (unless (tramp-equal-remote filename newname)
            (tramp-error
             v 'file-error
             "add-name-to-file: %s"
             "only implemented for same method, same user, same host"))
          ;; Do the 'confirm if exists' thing.
          (when (file-exists-p newname)
            ;; What to do?
            (if (or (%tramp-nil? ok-if-already-exists)
                    (and (number? ok-if-already-exists)
                         (not (yes-or-no-p
                               (format
                                "File %s already exists; make it a link anyway?"
                                localname)))))
                (tramp-error v 'file-already-exists newname)
                (delete-file newname)))
          (tramp-flush-file-properties v localname)
          (copy-file
           filename newname 'ok-if-already-exists 'keep-time
           'preserve-uid-gid 'preserve-permissions))))

    (define (tramp-handle-copy-directory
             directory newname . rest)
      "Like `copy-directory' for Tramp files."
      (let ((keep-date (if (pair? rest) (car rest) #f))
            (parents (if (and (pair? rest) (pair? (cdr rest)))
                         (cadr rest) #f))
            (copy-contents (if (and (pair? rest) (pair? (cdr rest))
                                    (pair? (cddr rest)))
                               (caddr rest) #f)))
        (tramp-skeleton-copy-directory
            directory newname keep-date parents copy-contents
          ;; We must do it file-wise.
          (tramp-run-real-handler
           'copy-directory
           (list directory newname keep-date parents copy-contents)))))

    (define (tramp-handle-directory-file-name directory)
      "Like `directory-file-name' for Tramp files."
      ;; If localname component of filename is "/", leave it unchanged.
      ;; Otherwise, remove any trailing slash from localname component.
      ;; Method, host, etc, are unchanged.
      (let loop ((directory directory))
        (let ((again
               (with-parsed-tramp-file-name directory #f
                 (set! localname (file-name-unquote localname))
                 (and (length> localname 0)
                      (char=? (integer->char
                               (aref localname
                                     (- (string-length localname) 1)))
                              #\/)
                      (not (string=? localname "/"))))))
          (if (%tramp-nonnil? again)
              (loop (%substring directory 0 -1))
              directory))))

    (define (tramp-handle-directory-files
             directory . rest)
      "Like `directory-files' for Tramp files."
      (let ((full (if (pair? rest) (car rest) #f))
            (match (if (and (pair? rest) (pair? (cdr rest)))
                       (cadr rest) #f))
            (nosort (if (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)))
                        (caddr rest) #f))
            (count (if (and (pair? rest) (pair? (cdr rest))
                            (pair? (cddr rest))
                            (pair? (cdddr rest)))
                       (cadddr rest) #f)))
        (tramp-skeleton-directory-files directory full match nosort count
          (nreverse (file-name-all-completions "" directory)))))

    (define (tramp-handle-directory-files-and-attributes
             directory . rest)
      "Like `directory-files-and-attributes' for Tramp files."
      (let ((full (if (pair? rest) (car rest) #f))
            (match (if (and (pair? rest) (pair? (cdr rest)))
                       (cadr rest) #f))
            (nosort (if (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)))
                        (caddr rest) #f))
            (id-format (if (and (pair? rest) (pair? (cdr rest))
                                (pair? (cddr rest))
                                (pair? (cdddr rest)))
                           (cadddr rest) #f))
            (count (if (and (pair? rest) (pair? (cdr rest))
                            (pair? (cddr rest))
                            (pair? (cdddr rest))
                            (pair? (cddddr rest)))
                       (car (cddddr rest)) #f)))
        (mapcar
         (lambda (x)
           (cons x (file-attributes
                    (if (%tramp-nonnil? full)
                        x
                        (expand-file-name x directory))
                    id-format)))
         (directory-files directory full match nosort count))))

    (define (tramp-handle-dired-uncache dir)
      "Like `dired-uncache' for Tramp files."
      (with-parsed-tramp-file-name
          (if (file-directory-p dir) dir (file-name-directory dir)) #f
        (tramp-flush-directory-properties v localname)))

    (define (tramp-handle-expand-file-name name . rest)
      "Like `expand-file-name' for Tramp files."
      (let ((dir (if (pair? rest) (car rest) #f)))
        (tramp-skeleton-expand-file-name name dir
          ;; Expand tilde.  Usually, the methods applying this handler
          ;; do not support tilde expansion.  But users could declare a
          ;; respective connection property.  (Bug#53847)
          (when (string-match
                 (rx bos "~" (group (* (not "/"))) (group (* nonl)) eos)
                 localname)
            (let ((uname (match-string 1 localname))
                  (fname (match-string 2 localname))
                  (hname #f))
              (when (tramp-string-empty-or-nil-p uname)
                (set! uname user))
              (set! hname (tramp-get-home-directory v uname))
              (when (%tramp-nonnil? hname)
                (set! localname (concat hname fname))))))))

    (define (tramp-handle-file-accessible-directory-p filename)
      "Like `file-accessible-directory-p' for Tramp files."
      (and (file-directory-p filename)
           (file-readable-p filename)))

    (define (tramp-handle-file-directory-p filename)
      "Like `file-directory-p' for Tramp files."
      (or
       ;; `file-directory-p' is used as predicate for file name
       ;; completion.  Sometimes, when a connection is not established
       ;; yet, it is desirable to return t immediately for
       ;; "/method:foo:" or "/method:foo:/".  It can be expected that
       ;; this is always a directory.
       (tramp-string-empty-or-nil-p (tramp-file-local-name filename))
       (string-equal (tramp-file-local-name filename) "/")
       ;; `file-truename' could raise an error, for example due to a
       ;; cyclic symlink.
       (ignore-errors
         (eq? (file-attribute-type
               (file-attributes (file-truename filename)))
              #t))))

    (define (tramp-handle-file-equal-p filename1 filename2)
      "Like `file-equal-p' for Tramp files."
      ;; Native `file-equal-p' calls `file-truename', which requires a
      ;; remote connection.  This can be avoided, if FILENAME1 and
      ;; FILENAME2 are not located on the same remote host.
      (if (tramp-equal-remote
           (expand-file-name filename1) (expand-file-name filename2))
          (tramp-run-real-handler 'file-equal-p (list filename1 filename2))
          #f))

    (define (tramp-handle-file-exists-p filename)
      "Like `file-exists-p' for Tramp files."
      (tramp-skeleton-file-exists-p filename
        (not (%tramp-nil? (file-attributes filename)))))

    (define (tramp-handle-file-in-directory-p filename directory)
      "Like `file-in-directory-p' for Tramp files."
      ;; Native `file-in-directory-p' calls `file-truename', which
      ;; requires a remote connection.  This can be avoided, if
      ;; FILENAME and DIRECTORY are not located on the same remote host.
      (if (tramp-equal-remote
           (expand-file-name filename) (expand-file-name directory))
          (tramp-run-real-handler
           'file-in-directory-p (list filename directory))
          #f))

    (define (tramp-handle-file-local-copy filename)
      "Like `file-local-copy' for Tramp files."
      (tramp-skeleton-file-local-copy filename
        (copy-file filename tmpfile 'ok-if-already-exists 'keep-time)))

    (define (tramp-handle-file-modes filename . rest)
      "Like `file-modes' for Tramp files."
      (let ((flag (if (pair? rest) (car rest) #f)))
        (let ((attrs (file-attributes filename)))
          (if (%tramp-nonnil? attrs)
              (let ((mode-string (file-attribute-modes attrs)))
                (if (%tramp-nonnil? mode-string)
                    (if (and (not (eq? flag 'nofollow))
                             (char=? (integer->char (aref mode-string 0)) #\l))
                        (file-modes (file-truename filename))
                        (tramp-mode-string-to-int mode-string))
                    #f))
              #f))))

    ;; Localname manipulation functions that grok Tramp localnames...
    (define (tramp-handle-file-name-as-directory file)
      "Like `file-name-as-directory' for Tramp files."
      ;; `file-name-as-directory' would be sufficient except localname
      ;; is the empty string.  Suppress adding a hop to
      ;; `tramp-default-proxies-alist' due to non-expanded default
      ;; values.
      (let ((v (tramp-dissect-file-name file #t)))
        (parameterize ((*tramp-default-proxies-alist* tramp-cache-undefined))
          ;; Run the command on the localname portion only unless we are
          ;; in completion mode.
          (tramp-make-tramp-file-name
           v (or (and (tramp-string-empty-or-nil-p
                       (tramp-file-name-localname v))
                      (not (tramp-connectable-p file)))
                 (tramp-run-real-handler
                  'file-name-as-directory
                  (list (tramp-file-name-localname v))))))))

    (define (tramp-handle-file-name-case-insensitive-p filename)
      "Like `file-name-case-insensitive-p' for Tramp files."
      ;; We make it a connection property, assuming that all file
      ;; systems on the remote host behave similar.  This might be wrong
      ;; for mounted NFS directories or SMB shares; such more granular
      ;; tests will be added in case they are needed.
      (set! filename (expand-file-name filename))
      (with-parsed-tramp-file-name filename #f
        (or ;; Maybe there is a default value.
         (tramp-get-method-parameter v 'tramp-case-insensitive)
         ;; There isn't.  So we must check, in case there's a connection
         ;; already.
         ;; Note: We cannot use it as DEFAULT value of
         ;; `tramp-get-method-parameter', because it would be evalled
         ;; during the call.
         (and (parameterize ((*non-essential* #t))
                (tramp-connectable-p v))
              (with-tramp-connection-property v "case-insensitive"
                (ignore-errors
                  (with-tramp-progress-reporter v 5 "Checking case-insensitive"
                    ;; The idea is to compare a file with lower case
                    ;; letters with the same file with upper case letters.
                    (parameterize ((*case-fold-search* #f))
                      (let ((candidate (directory-file-name filename))
                            (tmpfile #f))
                        ;; Check, whether we find an existing file with
                        ;; lower case letters.  This avoids us to create
                        ;; a temporary file.
                        (while (and (string-match-p
                                     (rx lower)
                                     (tramp-file-local-name candidate))
                                    (not (file-exists-p candidate)))
                          (set! candidate
                                (directory-file-name
                                 (file-name-directory candidate))))
                        ;; Nothing found, so we must use a temporary file
                        ;; for comparison.
                        (unless (string-match-p
                                 (rx lower)
                                 (tramp-file-local-name candidate))
                          (set! tmpfile
                                (call-with-buffer-local
                                 'default-directory
                                 (file-name-directory filename)
                                 (lambda ()
                                   (make-nearby-temp-file "tramp."))))
                          (set! candidate tmpfile))
                        ;; Check for the existence of the same file with
                        ;; upper case letters.
                        (dynamic-wind
                          (lambda () #f)
                          (lambda ()
                            (file-exists-p
                             (concat
                              (file-remote-p candidate)
                              (upcase (tramp-file-local-name candidate)))))
                          (lambda ()
                            (when tmpfile (delete-file tmpfile)))))))))))))

    (define (tramp-handle-file-name-completion
             filename directory . rest)
      "Like `file-name-completion' for Tramp files."
      (let ((predicate (if (pair? rest) (car rest) #f))
            (hits-ignored-extensions #f)
            (fnac #f))
        (set! fnac (file-name-all-completions filename directory))
        ;; "." and ".." are never interesting as completions, and are
        ;; actually in the way in a directory with only one file.  See
        ;; file_name_completion() in dired.c.
        (when (and (pair? fnac)
                   (= (length (seq-difference fnac '("./" "../"))) 1))
          (set! fnac (seq-difference fnac '("./" "../"))))
        (or
         (try-completion
          filename fnac
          (lambda (x)
            (if (funcall (or predicate identity)
                         (expand-file-name x directory))
                (not
                 (and (*completion-ignored-extensions*)
                      (string-match-p
                       (rx-to-string
                        `(: (| ,@(*completion-ignored-extensions*)) eos)) x)
                      ;; We remember the hit.
                      (begin
                        (set! hits-ignored-extensions
                              (cons x (or hits-ignored-extensions '())))
                        #t)))
                #f)))
         ;; No match.  So we try again for ignored files.
         (try-completion filename hits-ignored-extensions))))

    (define (tramp-handle-file-name-directory file)
      "Like `file-name-directory' for Tramp files."
      ;; Everything except the last filename thing is the directory.  We
      ;; cannot apply `with-parsed-tramp-file-name', because this
      ;; expands the remote file name parts.  Suppress adding a hop to
      ;; `tramp-default-proxies-alist' due to non-expanded default
      ;; values.
      (let ((v (tramp-dissect-file-name file #t)))
        (parameterize ((*tramp-default-proxies-alist* tramp-cache-undefined))
          ;; Run the command on the localname portion only.  If this
          ;; returns nil, mark also the localname part of `v' as nil.
          (tramp-make-tramp-file-name
           v (or (tramp-run-real-handler
                  'file-name-directory
                  (list (tramp-file-name-localname v)))
                 'noloc)))))

    (define (tramp-handle-file-name-nondirectory file)
      "Like `file-name-nondirectory' for Tramp files."
      (with-parsed-tramp-file-name file #f
        (tramp-run-real-handler 'file-name-nondirectory (list localname))))

    (define (tramp-handle-file-newer-than-file-p file1 file2)
      "Like `file-newer-than-file-p' for Tramp files."
      (cond
       ((not (file-exists-p file1)) #f)
       ((not (file-exists-p file2)) #t)
       ;; Tramp reads and writes timestamps on second level.  So we
       ;; round the timestamps to seconds without fractions.
       (else
        (time-less-p
         (time-convert
          (file-attribute-modification-time (file-attributes file2))
          'integer)
         (time-convert
          (file-attribute-modification-time (file-attributes file1))
          'integer)))))

    (define (tramp-handle-file-readable-p filename)
      "Like `file-readable-p' for Tramp files."
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (with-tramp-file-property v localname "file-readable-p"
          (or (tramp-check-cached-permissions v #\r 'force)
              ;; `tramp-check-cached-permissions' doesn't handle symbolic
              ;; links.
              (and-let* ((symlink (file-symlink-p filename))
                         ((stringp symlink))
                         ((file-readable-p (file-truename filename)))))))))

    (define (tramp-handle-file-regular-p filename)
      "Like `file-regular-p' for Tramp files."
      (and (file-exists-p filename)
           ;; Sometimes, `file-attributes' does not return a proper value
           ;; even if `file-exists-p' does.  Protect by `ignore-errors',
           ;; because `file-truename' could raise an error for cyclic
           ;; symlinks.
           (ignore-errors
             (let ((attr (file-attributes filename)))
               (when (%tramp-nonnil? attr)
                 (cond
                  ((char=? (integer->char
                            (aref (file-attribute-modes attr) 0))
                           #\-)
                   #t)
                  ((char=? (integer->char
                            (aref (file-attribute-modes attr) 0))
                           #\l)
                   (file-regular-p (file-truename filename)))
                  (else #f)))))))

    (define (tramp-handle-file-remote-p
             filename . rest)
      "Like `file-remote-p' for Tramp files.
It supports the additional IDENTIFICATION `hop'.
For the `host' IDENTIFICATION, both host name and port number (if
existing) are returned."
      ;; We do not want traces in the debug buffer.
      (parameterize ((*tramp-verbose* (min (*tramp-verbose*) 3)))
        (let ((identification (if (pair? rest) (car rest) #f))
              (connected (if (and (pair? rest) (pair? (cdr rest)))
                             (cadr rest) #f)))
          (if (tramp-tramp-file-p filename)
              (let* ((o (tramp-dissect-file-name filename))
                   (p (and (not (eq? connected 'never))
                           (tramp-get-connection-process o)))
                   (c (and (process-live-p p)
                           (tramp-get-connection-property p "connected"))))
              ;; We expand the file name only, if there is already a
              ;; connection.
              (with-parsed-tramp-file-name
                  (if (%tramp-nonnil? c)
                      (expand-file-name filename)
                      filename) #f
                (and (or (%tramp-nil? connected)
                         (eq? connected 'never)
                         (%tramp-nonnil? c))
                     (cond
                      ((eq? identification 'method) method)
                      ;; Domain and port are appended to user and host,
                      ;; respectively.
                      ((eq? identification 'user)
                       (tramp-file-name-user-domain v))
                      ((eq? identification 'host)
                       (tramp-file-name-host-port v))
                      ((eq? identification 'localname) localname)
                      ;; Hop exists only in original dissected file name.
                      ((eq? identification 'hop)
                       (tramp-file-name-hop o))
                      (else (tramp-make-tramp-file-name v 'noloc))))))
                #f))))

    (define (tramp-handle-file-selinux-context filename)
      "Like `file-selinux-context' for Tramp files."
      ;; Return nil context.
      (list #f #f #f #f))

    (define (tramp-handle-file-symlink-p filename)
      "Like `file-symlink-p' for Tramp files."
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        ;; Some operations, like `file-truename', set the file property
        ;; "file-symlink-marker".  We can use it as indicator, and avoid
        ;; a possible call of `file-attributes'.
        (if (or (tramp-get-file-property
                 v localname "file-symlink-marker")
                (not (tramp-file-property-p
                      v localname "file-symlink-marker")))
            (let ((x (file-attribute-type (file-attributes filename))))
              (and (stringp x) x))
            #f)))

    (define (tramp-handle-file-truename filename)
      "Like `file-truename' for Tramp files."
      (tramp-skeleton-file-truename filename
        (let ((result (directory-file-name localname))
              (numchase 0)
              ;; Don't make the following value larger than necessary.
              ;; People expect an error message in a timely fashion when
              ;; something is wrong; otherwise they might think that
              ;; Emacs is hung.  Of course, correctness has to come
              ;; first.
              (numchase-limit 20)
              ;; Unquoting could enable encryption.
              (tramp-crypt-enabled #f)
              (symlink-target #f))
          (while (let ((st (file-symlink-p
                            (tramp-make-tramp-file-name v result))))
                   (set! symlink-target st)
                   (and (%tramp-nonnil? st)
                        (< numchase numchase-limit)))
            (set! numchase (+ numchase 1))
            (set! result
                  (if (tramp-tramp-file-p symlink-target)
                      (file-name-quote symlink-target 'top)
                      (tramp-drop-volume-letter
                       (expand-file-name
                        symlink-target
                        (file-name-directory result)))))
            (when (>= numchase numchase-limit)
              (tramp-error
               v 'file-error
               "Maximum number (%d) of symlinks exceeded"
               numchase-limit)))
          (directory-file-name result))))

    (define (tramp-handle-file-writable-p filename)
      "Like `file-writable-p' for Tramp files."
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (with-tramp-file-property v localname "file-writable-p"
          (if (file-exists-p filename)
              (or (tramp-check-cached-permissions v #\w 'force)
                  ;; `tramp-check-cached-permissions' doesn't handle
                  ;; symbolic links.
                  (and-let* ((symlink (file-symlink-p filename))
                             ((stringp symlink))
                             ((file-writable-p
                               (file-truename filename)))))
              ;; If file doesn't exist, check if directory is writable.
              (and (file-directory-p (file-name-directory filename))
                   (file-writable-p (file-name-directory filename))))))))



    (define-custom *tramp-allow-unsafe-temporary-files* #f
      "Whether root-owned auto-save, backup or lock files can be written to \"/tmp\"."
      :version "28.1"
      :type 'boolean)
    ;; ^ GNU Emacs's `tramp-allow-unsafe-temporary-files`
    ;; (`tramp.el:4818').

    (define (tramp-handle-find-backup-file-name filename)
      "Like `find-backup-file-name' for Tramp files."
      (let ((default-directory (file-name-directory filename)))
        (if (and (%tramp-nonnil? (make-backup-files)))
            (with-parsed-tramp-file-name filename #f
              (let ((result
                     (parameterize
                         ((backup-directory-alist
                           (if (*tramp-backup-directory-alist*)
                               (mapcar
                                (lambda (x)
                                  (cons
                                   (car x)
                                   (if (and (stringp (cdr x))
                                            (file-name-absolute-p (cdr x))
                                            (not (tramp-tramp-file-p (cdr x))))
                                       (tramp-make-tramp-file-name v (cdr x))
                                       (cdr x))))
                                (*tramp-backup-directory-alist*))
                               (backup-directory-alist))))
                       ;; Run plain `find-backup-file-name'.
                       (tramp-run-real-handler
                        'find-backup-file-name (list filename)))))
                ;; Protect against security hole.
                (when (and (not (*tramp-allow-unsafe-temporary-files*))
                           (not (%tramp-nonnil? (backup-inhibited)))
                           (file-in-directory-p
                            (car result) (temporary-file-directory))
                           (= (or (file-attribute-user-id
                                   (file-attributes filename 'integer))
                                  tramp-unknown-id-integer)
                              tramp-root-id-integer)
                           (not (with-tramp-connection-property
                                    (tramp-get-process v)
                                    "unsafe-temporary-file"
                                  (yes-or-no-p
                                   (concat
                                    "Backup file on local temporary directory, "
                                    "do you want to continue?")))))
                  (tramp-error v 'file-error "Unsafe backup file name"))
                result))
            #f)))

    (define (tramp-handle-insert-directory
             filename switches . rest)
      "Like `insert-directory' for Tramp files."
      (let ((wildcard (if (pair? rest) (car rest) #f))
            (full-directory-p (if (and (pair? rest) (pair? (cdr rest)))
                                  (cadr rest) #f)))
        (unless switches (set! switches ""))
        ;; Mark trailing "/".
        (when (and (directory-name-p filename)
                   (not (%tramp-nonnil? full-directory-p)))
          (set! switches (concat switches "F")))
        ;; Check, whether directory is accessible.
        (unless (%tramp-nonnil? wildcard)
          (access-file filename "Reading directory"))
        (with-parsed-tramp-file-name (expand-file-name filename) #f
          (with-tramp-progress-reporter
              v 0 (format "Opening directory %s" filename)
            ;; We bind `ls-lisp-emulation' to nil (which is GNU).
            ;; `ls-lisp-set-options' modifies `ls-lisp-ignore-case',
            ;; `ls-lisp-dirs-first' and `ls-lisp-verbosity', so we bind them
            ;; as well.  We don't want to use `insert-directory-program'.
            (parameterize ((*ls-lisp-emulation* #f)
                           (*ls-lisp-ignore-case* #f)
                           (*ls-lisp-dirs-first* #f)
                           (*ls-lisp-verbosity* #f)
                           (*ls-lisp-use-insert-directory-program* #f))
              ;; Set proper options based on `ls-lisp-emulation'.
              (ls-lisp-set-options)
              (tramp-run-real-handler
               'insert-directory
               (list filename switches wildcard full-directory-p))
              ;; `ls-lisp' always returns full listings.  We must remove
              ;; superfluous parts.
              (unless (string-search "l" switches)
                (save-excursion
                  (goto-char (point-min))
                  (let loop ()
                    (let ((start
                           (text-property-not-all
                            (point) (line-end-position) 'dired-filename #t)))
                      (when (%tramp-nonnil? start)
                        (delete-region
                         start
                         (or (text-property-any
                              start (line-end-position) 'dired-filename #t)
                             (line-end-position)))
                        (if (= (line-beginning-position) (line-end-position))
                            ;; Empty line.
                            (let ((p (point)))
                              (forward-line)
                              (delete-region p (point)))
                            (forward-line))
                        (loop)))))))))))

    (define (tramp-handle-insert-file-contents filename . rest)
      "Like `insert-file-contents' for Tramp files."
      (let ((visit (if (pair? rest) (car rest) #f))
            (beg (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
            (end (if (and (pair? rest) (pair? (cdr rest))
                          (pair? (cddr rest)))
                     (caddr rest) #f))
            (replace (if (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest))
                              (pair? (cdddr rest)))
                         (cadddr rest) #f)))
        (barf-if-buffer-read-only)
        (set! filename (expand-file-name filename))
        (let ((result #f) (local-copy #f) (remote-copy #f))
          (with-parsed-tramp-file-name filename #f
            (dynamic-wind
              (lambda () #f)
              (lambda ()
                (condition-case err
                  (tramp-barf-if-file-missing
                      v filename
                    (with-tramp-progress-reporter
                        v 3 (format-message "Inserting `%s'" filename)
                      (if (and (tramp-local-host-p v)
                               (parameterize ((*file-name-handler-alist* '()))
                                 (file-readable-p localname)))
                          ;; Short track: if we are on the local host, we
                          ;; can run directly.
                          (set! result
                                (tramp-run-real-handler
                                 'insert-file-contents
                                 (list localname visit beg end replace)))
                          (begin
                            ;; When we shall insert only a part of the
                            ;; file, we copy this part.  This works only
                            ;; for the shell file name handlers.
                            (when (and (or (%tramp-nonnil? beg)
                                           (%tramp-nonnil? end))
                                       (tramp-sh-file-name-handler-p v))
                              (set! remote-copy
                                    (tramp-make-tramp-temp-file v))
                              ((*tramp-send-command-function*)
                               v
                               (cond
                                ((and (%tramp-nonnil? beg)
                                      (%tramp-nonnil? end))
                                 (format "dd bs=1 skip=%d if=%s count=%d of=%s"
                                         beg
                                         (tramp-shell-quote-argument localname)
                                         (- end beg) remote-copy))
                                ((%tramp-nonnil? beg)
                                 (format "dd bs=1 skip=%d if=%s of=%s"
                                         beg
                                         (tramp-shell-quote-argument localname)
                                         remote-copy))
                                (else
                                 (format "dd bs=1 count=%d if=%s of=%s"
                                         end
                                         (tramp-shell-quote-argument localname)
                                         remote-copy))))
                              (set!tramp-temp-buffer-file-name #f)
                              (set! beg #f)
                              (set! end #f))

                            ;; `insert-file-contents-literally' takes care
                            ;; to avoid calling jka-compr.el and epa.el.
                            ;; By let-binding `inhibit-file-name-operation',
                            ;; we propagate that care to the
                            ;; `file-local-copy' operation.
                            (set! local-copy
                                  (parameterize
                                      ((*inhibit-file-name-operation*
                                        (if (eq? (*inhibit-file-name-operation*)
                                                 'insert-file-contents)
                                            'file-local-copy
                                            (*inhibit-file-name-operation*))))
                                    (cond
                                     ((stringp remote-copy)
                                      (file-local-copy
                                       (tramp-make-tramp-file-name
                                        v remote-copy)))
                                     ((stringp (tramp-temp-buffer-file-name))
                                      (copy-file
                                       filename
                                       (tramp-temp-buffer-file-name)
                                       'ok)
                                      (tramp-temp-buffer-file-name))
                                     (else (file-local-copy filename)))))

                            ;; When the file is not readable for the owner,
                            ;; it cannot be inserted, even if it is readable
                            ;; for the group or for everybody.
                            (set-file-modes local-copy #o600)

                            (when (and (%tramp-nil? remote-copy)
                                       (tramp-get-method-parameter
                                        v 'tramp-copy-keep-tmpfile))
                              ;; We keep the local file for performance
                              ;; reasons, useful for "rsync".
                              (set!tramp-temp-buffer-file-name local-copy))

                            ;; We must ensure that
                            ;; `file-coding-system-alist' matches
                            ;; `local-copy'.
                            (set! result
                                  (parameterize
                                      ((*file-coding-system-alist*
                                        (tramp-find-file-name-coding-system-alist
                                         filename local-copy)))
                                    (insert-file-contents
                                     local-copy visit beg end replace)))))))
                  (file-error
                   (let ((*tramp-verbose* (if visit 0 (*tramp-verbose*))))
                     (tramp-error v 'file-missing filename)))
                  (error
                   (add-hook *find-file-not-found-functions*
                             (lambda () (signal (car err) (cdr err)))
                             #f #t)
                   (signal (car err) (cdr err)))))
              (lambda ()
                ;; Save exit.
                (when (%tramp-nonnil? visit)
                  (set!buffer-file-name (current-buffer) filename)
                  (set!buffer-read-only (current-buffer)
                                        (not (file-writable-p filename)))
                  (set-visited-file-modtime)
                  (set-buffer-modified-p #f))
                (when (and (stringp local-copy)
                           (or (%tramp-nonnil? remote-copy)
                               (%tramp-nil?
                                (tramp-temp-buffer-file-name))))
                  (delete-file local-copy))
                (when (stringp remote-copy)
                  (delete-file
                   (tramp-make-tramp-file-name v remote-copy))))))
          ;; Result.
          (cons filename (cdr result)))))

    (define (tramp-ps-time)
      "Read printed time oif \"ps\" in format \"[[DD-]hh:]mm:ss\".
Return it as number of seconds.  Used in `tramp-process-attributes-ps-format'."
      ;; `tramp.el:5025'.
      (search-forward-regexp (rx (+ blank)))
      (search-forward-regexp
       (rx (? (? (group (+ digit)) "-")
              (group (+ digit)) ":")
           (group (+ digit)) ":"
           ;; Seconds can also be a floating point num.
           (group (+ (any "." digit))))
       (line-end-position) #t)
      (+ (* 24 60 60 (string-to-number (or (match-string 1) "0")))
         (* 60 60 (string-to-number (or (match-string 2) "0")))
         (* 60 (string-to-number (or (match-string 3) "0")))
         (string-to-number (or (match-string 4) "0"))))

    (define %tramp-process-attribute-functions
      ;; Emacs resolves a symbol in `tramp-process-attributes-ps-format'
      ;; through its function obarray (`fboundp' + `funcall'); there is
      ;; no obarray here, so the functions the shipped formats name are
      ;; this table (`tramp.el:5025').
      (list (cons 'tramp-ps-time tramp-ps-time)))

    (define (%tramp-read-from-buffer)
      ;; Emacs's `(read (current-buffer))' in
      ;; `tramp-get-process-attributes': read one datum and leave point
      ;; after it.  The reader is Scheme's (`read-from-string'), so the
      ;; datum is read from the text between point and the end of the
      ;; line (the ps fields are single-line tokens; copying to
      ;; `point-max' for every one of the ~500 lines is quadratic).
      (let* ((start (point))
             (end (line-end-position))
             (result (read-from-string
                      (buffer-substring-no-properties start end))))
        (goto-char (+ start (cdr result)))
        (car result)))

    (define tramp-process-attributes-ps-args
      (list "-eww"
            "-o"
            (string-join
             '("pid"
               "euid"
               "euser"
               "egid"
               "egroup"
               "comm:80"
               "state"
               "ppid"
               "pgrp"
               "sess"
               "tname"
               "tpgid"
               "min_flt"
               "maj_flt"
               "times"
               "pri"
               "nice"
               "thcount"
               "vsize"
               "rss"
               "etimes"
               "pcpu"
               "pmem"
               "args")
             ","))
      ;; ^ `tramp.el:5040'.  Emacs defines it with a backquote; this is
      ;;   the same list.
      )

    (define tramp-process-attributes-ps-format
      '((pid . number)
        (euid . number)
        (user . string)
        (egid . number)
        (group . string)
        (comm . 80)
        (state . string)
        (ppid . number)
        (pgrp . number)
        (sess . number)
        (ttname . string)
        (tpgid . number)
        (minflt . number)
        (majflt . number)
        (time . number)
        (pri . number)
        (nice . number)
        (thcount . number)
        (vsize . number)
        (rss . number)
        (etime . number)
        (pcpu . number)
        (pmem . number)
        (args))
      ;; ^ `tramp.el:5074'.  `(args)` is Emacs's `(args . nil)': the
      ;;   cdr is the empty list, which is nil in Elisp.
      )

    (define (tramp-get-process-attributes vec)
      "Return all process attributes for connection VEC.
Parsing the remote \"ps\" output is controlled by
`tramp-process-attributes-ps-args' and
`tramp-process-attributes-ps-format'.

It is not guaranteed, that all process attributes as described in
`process-attributes' are returned.  The additional attribute
`pid' shall be returned always."
      ;; `tramp.el:5110'.
      (with-tramp-connection-property vec " process-attributes"
        (ignore-errors
          (with-temp-buffer
            (hack-connection-local-variables-apply
             (connection-local-criteria-for-default-directory))
            ;; (pop-to-buffer (current-buffer))
            (if (zerop
                 (apply process-file "ps" #f #t #f
                        tramp-process-attributes-ps-args))
                (let ((result '()) (res '()))
                  (goto-char (point-min))
                  (while (not (eobp))
                    ;; (tramp-test-message
                    ;;  "%s" (buffer-substring (point) (line-end-position)))
                    (when (save-excursion
                            (search-forward-regexp
                             (rx digit) (line-end-position) #t))
                      (set! res '())
                      (dolist (elt tramp-process-attributes-ps-format)
                        (push
                         (cons
                          (car elt)
                          (cond
                           ((eq? (cdr elt) 'number)
                            (%tramp-read-from-buffer))
                           ((eq? (cdr elt) 'string)
                            (search-forward-regexp (rx (+ (not blank))))
                            (match-string 0))
                           ((number? (cdr elt))
                            (search-forward-regexp (rx (+ blank)))
                            (search-forward-regexp
                             (rx (+ nonl)) (+ (point) (cdr elt)))
                            (string-trim (match-string 0)))
                           ((assq (cdr elt)
                                  %tramp-process-attribute-functions)
                            => (lambda (cell) (funcall (cdr cell))))
                           ((%tramp-nil? (cdr elt))
                            (search-forward-regexp (rx (+ blank)))
                            (buffer-substring (point) (line-end-position)))))
                         res))
                      ;; `nice' could be `-'.
                      (set! res (rassq-delete-all '- res))
                      (push (append res) result))
                    (forward-line))
                  ;; Return result.
                  result)
                #f)))))

    (define (tramp-handle-list-system-processes)
      "Like `list-system-processes' for Tramp files."
      ;; `tramp.el:5163'.
      (let ((v (tramp-dissect-file-name (default-directory))))
        (tramp-flush-connection-property v " process-attributes")
        (mapcar (lambda (x) (cdr (assq 'pid x)))
                (tramp-get-process-attributes v))))

    (define (tramp-get-lock-file file)
      "Read lockfile info of FILE.
Return nil when there is no lockfile."
      ;; `tramp.el:5169'.
      (let ((lockname (make-lock-file-name file)))
        (if lockname
            (or (file-symlink-p lockname)
                (if (file-readable-p lockname)
                    (with-temp-buffer
                      (insert-file-contents-literally lockname)
                      (buffer-string))
                    #f))
            #f)))

    (define (tramp-lock-pid)
      "The buffer-local random lock pid."
      (buffer-local-value (current-buffer) 'tramp-lock-pid #f))

    (define (set!tramp-lock-pid value)
      (set-buffer-local-value! (current-buffer) 'tramp-lock-pid value))

    (define (tramp-get-lock-pid file)
      "Determine pid for lockfile of FILE."
      ;; `tramp.el:5183'.  Not all Tramp methods use an own process, so
      ;; a random number is as good as a process id.
      (with-current-buffer
          (tramp-get-connection-buffer (tramp-dissect-file-name file))
        (or (tramp-lock-pid)
            (let ((pid (number->string (random most-positive-fixnum))))
              (set!tramp-lock-pid pid)
              pid))))

    (define tramp-lock-file-info-regexp
      (rx bos (group (+ nonl)) "@" (group (+ nonl)) (literal ".")
          (group (+ digit)) (? ":" (? "-") (+ digit)) eos))
    ;; ^ GNU Emacs's `tramp-lock-file-info-regexp' (`tramp.el:5193'):
    ;;   USER@HOST.PID[:BOOT_TIME].

    (define (tramp-handle-file-locked-p file)
      "Like `file-locked-p' for Tramp files."
      ;; `tramp.el:5201'.
      (let ((info (tramp-get-lock-file file)))
        (if info
            (let ((match (string-match tramp-lock-file-info-regexp info)))
              (if match
                  (let ((user (match-string 1 info))
                        (host (match-string 2 info))
                        (pid (match-string 3 info)))
                    (if (and (string-equal user (user-login-name))
                             (string-equal host tramp-system-name)
                             (string-equal pid (tramp-get-lock-pid file)))
                        #t
                        user))
                  #f))
            #f)))

    (define (tramp-handle-lock-file file)
      "Like `lock-file' for Tramp files."
      ;; `tramp.el:5212'.
      (call-with-current-continuation
       (lambda (dont-lock)
         (unless (eq? (file-locked-p file) #t)
           ;; See if this file is visited and has changed on disk since
           ;; it was visited.
           (when (and (buffer-file-truename)
                      (not (verify-visited-file-modtime))
                      (file-exists-p file))
             ;; In filelock.c, `userlock--ask-user-about-supersession-threat'
             ;; is called, which also checks file contents.  This is
             ;; unwise for remote files.
             (ask-user-about-supersession-threat file))
           (let ((info (tramp-get-lock-file file)))
             (when info
               (let ((match (string-match tramp-lock-file-info-regexp info)))
                 (when match
                   (unless (ask-user-about-lock
                            file
                            (format "%s@%s (pid %s)"
                                    (match-string 1 info)
                                    (match-string 2 info)
                                    (match-string 3 info)))
                     (dont-lock #f))))))
           (let ((lockname (make-lock-file-name file))
                 (info (format "%s@%s.%s" (user-login-name)
                               tramp-system-name
                               (tramp-get-lock-pid file))))
             (when lockname
               ;; Protect against security hole.
               (with-parsed-tramp-file-name file #f
                 (when (and (not (*tramp-allow-unsafe-temporary-files*))
                            (create-lockfiles)
                            (file-in-directory-p lockname
                                                 (temporary-file-directory))
                            (= (or (file-attribute-user-id
                                    (file-attributes file 'integer))
                                   tramp-unknown-id-integer)
                               tramp-root-id-integer)
                            (not (with-tramp-connection-property
                                     (tramp-get-process v) "unsafe-temporary-file"
                                   (yes-or-no-p
                                    (concat
                                     "Lock file on local temporary directory, "
                                     "do you want to continue?")))))
                   (tramp-error v 'file-error "Unsafe lock file name")))
               ;; Do the lock.
               (parameterize ((*tramp-verbose* 0)
                              (*create-lockfiles* #f))
                 (condition-case err
                     (make-symbolic-link info lockname 'ok-if-already-exists)
                   (error
                    (with-file-modes #o0644
                      (write-region info #f lockname #f 'no-message))))))))
         #f)))

    (define (tramp-handle-make-lock-file-name file)
      "Like `make-lock-file-name' for Tramp files."
      ;; `tramp.el:5267'.
      (if (and (create-lockfiles)
               (not (*remote-file-name-inhibit-locks*)))
          (tramp-run-real-handler 'make-lock-file-name (list file))
          #f))

    (define (tramp-handle-unlock-file file)
      "Like `unlock-file' for Tramp files."
      ;; `tramp.el:5273'.
      (condition-case err
          (let* ((v (tramp-dissect-file-name file))
                 (connectable (and v (tramp-connectable-p v)))
                 (live (and connectable
                            (process-live-p (tramp-get-process v))))
                 (lockname (and live (make-lock-file-name file))))
            (if lockname
                (delete-file lockname)
                ;; Trigger the unlock error.  Be quiet if user isn't
                ;; interested in lock files.  See Bug#70900.
                (unless (or (not (create-lockfiles))
                            (*remote-file-name-inhibit-locks*))
                  (signal 'file-error
                          (list "Cannot remove lock file for" file)))))
        ;; `userlock--handle-unlock-error' checks for `create-lockfiles'
        ;; since Emacs 30.1, we don't need this check here, then.
        (error
         (unless (or (not (create-lockfiles))
                     (*remote-file-name-inhibit-locks*))
           (userlock--handle-unlock-error err))))
      #f)

    (define (%tramp-eval-form form)
      ;; GNU Emacs's `(eval FORM t)' in `tramp-add-hops' and
      ;; `tramp-compute-multi-hops': a regexp is self-evaluating and an
      ;; alist entry may carry an expression instead.  The evaluator is
      ;; Scheme's and the environment is the current module.
      (if (or (string? form) (char? form) (number? form) (boolean? form))
          form
          (eval form (current-module))))

    (define tramp-multi-hop-p-hook (make-parameter '()))
    ;; ^ GNU Emacs's `tramp-multi-hop-p-hook' (`tramp.el:5318').
    (register-hook! 'tramp-multi-hop-p-hook
                    (lambda (symbol) (tramp-multi-hop-p-hook))
                    (lambda (symbol value)
                      (tramp-multi-hop-p-hook value))
                    tramp-multi-hop-p-hook)

    (define (tramp-multi-hop-p vec)
      "Whether the method of VEC is capable of multi-hops."
      ;; `tramp.el:5323'.
      (parameterize ((*tramp-verbose* 0))
        (or (and (tramp-sh-file-name-handler-p vec)
                 (tramp-get-method-parameter vec 'tramp-login-args))
            (run-hook-with-args-until-success
             'tramp-multi-hop-p-hook vec))))

    (define (tramp-add-hops vec)
      "Add ad-hoc proxy definitions to `tramp-default-proxies-alist'."
      ;; `tramp.el:5330'.  Emacs's `(let (signal-hook-function changed)'
      ;; binds a hook this tree does not carry (`errors.scm`'s header).
      (when-let* (((not (eq? (*tramp-default-proxies-alist*)
                             tramp-cache-undefined)))
                  (hops (tramp-file-name-hop vec))
                  (item vec))
        (let ((changed #f))
          (dolist
              (proxy (reverse
                      (split-string hops tramp-postfix-hop-format 'omit)))
            (let* ((host-port (tramp-file-name-host-port item))
                   (host-port (and (stringp host-port)
                                   (rx bol (literal host-port) eol)))
                   (user-domain (tramp-file-name-user-domain item))
                   (user-domain (and (stringp user-domain)
                                     (rx bol (literal user-domain) eol)))
                   (proxy (concat tramp-prefix-format proxy
                                  tramp-postfix-host-format))
                   (entry (list host-port user-domain
                                (propertize proxy 'tramp-ad-hoc #t))))
              ;; Remove superfluous entries.
              (when (*tramp-show-ad-hoc-proxies*)
                (dolist (entry1 (*tramp-default-proxies-alist*))
                  (when (and (equal? host-port (car entry1))
                             (equal? user-domain (cadr entry1))
                             (not (equal? proxy (caddr entry1))))
                    (tramp-message
                     vec 5 "Remove %S from `tramp-default-proxies-alist'"
                     entry1)
                    ((*tramp-cleanup-connection-function*)
                     vec 'keep-debug 'keep-password 'keep-processes)
                    (*tramp-default-proxies-alist*
                     (delete entry1 (*tramp-default-proxies-alist*))))))
              ;; Add the hop.
              (unless (member entry (*tramp-default-proxies-alist*))
                (tramp-message
                 vec 5 "Add %S to `tramp-default-proxies-alist'" entry)
                (add-to-list *tramp-default-proxies-alist* entry)
                (set! changed #t))
              (set! item (tramp-dissect-file-name proxy))))
          ;; Save the new value.
          (when (and (*tramp-save-ad-hoc-proxies*) changed)
            ;; Emacs autoloads `customize-save-variable' and names the
            ;; unstarred option; this tree's option is the starred
            ;; parameter, so its symbol is what the custom writer takes.
            (customize-save-variable
             '*tramp-default-proxies-alist*
             (*tramp-default-proxies-alist*))))))

    (define (tramp-compute-multi-hops vec)
      "Expands VEC according to `tramp-default-proxies-alist'."
      ;; `tramp.el:5374'.
      (let ((saved-tdpa (*tramp-default-proxies-alist*))
            (target-alist (list vec))
            (item vec)
            (choices #f)
            (proxy #f))
        ;; `tramp-compute-multi-hops' could be called also for other file
        ;; name handlers, for example in `tramp-clear-passwd'.
        (when (tramp-sh-file-name-handler-p vec)
          ;; Ad-hoc proxy definitions.
          (tramp-add-hops vec)

          ;; Look for proxy hosts to be passed.
          (set! choices (*tramp-default-proxies-alist*))
          (while (pair? choices)
            (set! item (car choices))
            (set! choices (cdr choices))
            (set! proxy (%tramp-eval-form (nth 2 item)))
            (when (and
                   ;; Host.
                   (string-match-p
                    (let ((v (%tramp-eval-form (nth 0 item))))
                      (if (string? v) v ""))
                    (let ((v (tramp-file-name-host-port
                              (car target-alist))))
                      (if (string? v) v "")))
                   ;; User.
                   (string-match-p
                    (let ((v (%tramp-eval-form (nth 1 item))))
                      (if (string? v) v ""))
                    (let ((v (tramp-file-name-user-domain
                              (car target-alist))))
                      (if (string? v) v ""))))
              (if (null? proxy)
                  ;; No more hops needed.
                  (set! choices '())
                  ;; Replace placeholders.
                  (let ((proxy
                         (tramp-format-spec
                          proxy
                          (format-spec-make
                           #\u (or (tramp-file-name-user
                                    (car target-alist)) "")
                           #\h (or (tramp-file-name-host
                                    (car target-alist)) "")))))
                    (with-parsed-tramp-file-name proxy l
                      (when (member l target-alist)
                        (tramp-user-error
                         vec "Cycle proxy definition `%s' in multi-hop" proxy))
                      ;; Add the hop.
                      (push l target-alist)
                      ;; Start next search.
                      (set! choices (*tramp-default-proxies-alist*)))))))

          ;; Foreign and out-of-band methods are not supported for
          ;; multi-hops.
          (when (cdr target-alist)
            (set! choices target-alist)
            (while (pair? choices)
              (set! item (car choices))
              (set! choices (cdr choices))
              (unless (tramp-multi-hop-p item)
                (*tramp-default-proxies-alist* saved-tdpa)
                (tramp-user-error
                 vec "Method `%s' is not supported for multi-hops"
                 (tramp-file-name-method item)))))

          ;; Some methods ("su", "surs", "sg", "sudo", "sudors", "doas",
          ;; "run0", "ksu") do not use the host name in their command
          ;; template.  In this case, the remote file name must use either
          ;; a local host name (first hop), or a host name matching the
          ;; previous hop.
          (let ((previous-host
                 (let ((r (*tramp-local-host-regexp*)))
                   (if (%tramp-nonnil? r) r ""))))
            (set! choices target-alist)
            (while (pair? choices)
              (set! item (car choices))
              (set! choices (cdr choices))
              (let ((host (tramp-file-name-host item)))
                (unless
                    (or
                     ;; The host name is used for the remote shell command.
                     (member
                      "%h" (flatten-tree
                            (tramp-get-method-parameter
                             item 'tramp-login-args)))
                     ;; The host name must match previous hop.
                     (string-match-p previous-host host))
                  (*tramp-default-proxies-alist* saved-tdpa)
                  (tramp-user-error
                   vec "Host name `%s' does not match `%s'"
                   host previous-host))
                (set! previous-host (rx bol (literal host) eol))))))

        ;; Result.
        target-alist))

    (define tramp-extra-expand-args #f)
    ;; ^ GNU Emacs's `tramp-extra-expand-args' (`tramp.el:5457'): a
    ;;   connection-local variable a backend can set to a plist of extra
    ;;   `format-spec' entries.

    (define (tramp-expand-args vec parameter . rest)
      "Expand login arguments as given by PARAMETER in `tramp-methods'.
PARAMETER is a symbol like `tramp-login-args', denoting a list of
list of strings from `tramp-methods', containing %-sequences for
substitution.  DEFAULT is used when PARAMETER is not specified.
SPEC-LIST is a list of char/value pairs used for
`format-spec-make'.  It is appended by `tramp-extra-expand-args',
a connection-local variable."
      ;; `tramp.el:5460'.
      (let ((default (if (pair? rest) (car rest) #f))
            (spec-list (if (pair? rest) (cdr rest) '()))
            (args #f)
            (extra-spec-list #f)
            (spec #f))
        (set! args (tramp-get-method-parameter vec parameter default))
        (set! extra-spec-list
              (mapcar
               (lambda (x) (%tramp-eval-form x))
               (buffer-local-value
                (tramp-get-connection-buffer vec)
                'tramp-extra-expand-args
                tramp-extra-expand-args)))
        ;; Merge both spec lists.  Remove duplicate entries.
        (while (pair? spec-list)
          (unless (member (car spec-list) extra-spec-list)
            (set! extra-spec-list
                  (append (take 2 spec-list) extra-spec-list)))
          (set! spec-list (cddr spec-list)))
        (set! spec (apply format-spec-make extra-spec-list))
        ;; Expand format spec.
        (cond
         ((pair? args)
          (flatten-tree
           (mapcar
            (lambda (x)
              (set! x (mapcar (lambda (y) (tramp-format-spec y spec)) x))
              (if (member "" x) #f x))
            args)))
         ((%tramp-nonnil? args)
          (tramp-format-spec args spec))
         (else #f))))

    (define tramp-tainted-remote-process-buffers '())
    ;; ^ GNU Emacs's `tramp-tainted-remote-process-buffers'
    ;;   (`tramp-cmds.el:277'), placed here until `tramp-cmds.el` is
    ;;   ported because `tramp-post-process-creation` below calls its
    ;;   taint helper.

    (define (tramp-delete-tainted-remote-process-buffer-function)
      "Delete current buffer from `tramp-tainted-remote-process-buffers'."
      (set! tramp-tainted-remote-process-buffers
            (delete (current-buffer)
                    tramp-tainted-remote-process-buffers)))

    (define (tramp-taint-remote-process-buffer buffer)
      "Mark buffer as related to remote processes."
      (unless (member buffer tramp-tainted-remote-process-buffers)
        (set! tramp-tainted-remote-process-buffers
              (cons buffer tramp-tainted-remote-process-buffers))))

    (define (tramp-post-process-creation proc vec)
      "Apply actions after creation of process PROC."
      ;; `tramp.el:5492'.
      (process-put proc 'tramp-vector vec)
      (process-put proc 'adjust-window-size-function ignore)
      (set-process-query-on-exit-flag proc #f)
      (tramp-taint-remote-process-buffer (process-buffer proc))
      (when (process-command proc)
        (tramp-message vec 6 "%s"
                       (string-join (process-command proc) " "))))

    (define tramp-direct-async-process #f)
    ;; ^ GNU Emacs's `tramp-direct-async-process' (`tramp.el:5502'): a
    ;;   `defvar' intended to be connection-local.

    (define (tramp-direct-async-process-p . args)
      "Whether direct async `make-process' can be called."
      ;; `tramp.el:5507'.
      (let ((v (tramp-dissect-file-name (default-directory)))
            (buffer (plist-get args ':buffer))
            (stderr (plist-get args ':stderr)))
        ;; Since Tramp 2.7.1.  In a future release, we'll ignore this
        ;; connection property.
        (when (and (not (tramp-compat-connection-local-p
                         tramp-direct-async-process))
                   (tramp-connection-property-p v "direct-async-process"))
          (let ((msg (concat
                      "Connection property \"direct-async-process\" is deprecated, "
                      "use connection-local variable `tramp-direct-async-process'\n"
                      "See (info \"(tramp) Improving performance of "
                      "asynchronous remote processes\")")))
            (if (tramp-get-connection-property
                 tramp-null-hop "direct-async-process-warned")
                (tramp-message v 2 msg)
                (begin
                  (tramp-set-connection-property
                   tramp-null-hop "direct-async-process-warned" #t)
                  (tramp-warning v msg)))))

        (and ;; The method supports it.
             (tramp-get-method-parameter v 'tramp-direct-async)
             ;; It has been indicated.  We don't use the global value of
             ;; `tramp-direct-async-process'.
             (or (and (tramp-compat-connection-local-p
                       tramp-direct-async-process)
                      (tramp-compat-connection-local-value
                       tramp-direct-async-process))
                 ;; Deprecated setting.
                 (tramp-get-connection-property v "direct-async-process"))
             ;; There's no multi-hop.
             (or (not (tramp-multi-hop-p v))
                 (null? (cdr (tramp-compute-multi-hops v))))
             ;; There's no remote stdout or stderr file.
             (or (not (stringp buffer)) (not (tramp-tramp-file-p buffer)))
             (or (not (stringp stderr)) (not (tramp-tramp-file-p stderr))))))

    (define (tramp-local-environment-variable-p arg)
      "Return non-nil if ARG exists in default `process-environment'.
Tramp does not propagate local environment variables in remote
processes."
      ;; `tramp.el:5551'.  Emacs first asks `buffer-local-toplevel-value'
      ;; and falls back to the toplevel default; here `process-environment'
      ;; is a parameter plus an optional buffer-local slot (which
      ;; `eshell-var-initialize' writes).
      (or (let ((buf (current-buffer)))
            (and buf
                 (local-variable-p 'process-environment buf)
                 (member arg (buffer-local-value buf 'process-environment))))
          (member arg (*process-environment*))))

    (define (tramp-handle-make-process . args)
      "An alternative `make-process' implementation for Tramp files."
      ;; `tramp.el:5561'.
      (tramp-skeleton-make-process
       args #f #f
       (call-with-buffer-local
        'default-directory tramp-compat-temporary-file-directory
        (lambda ()
          ;; Check for `tramp-sh-file-name-handler' and
          ;; `adb-file-name-handler-p', because something is different
          ;; between tramp-sh.el, and tramp-adb.el or tramp-sshfs.el.
          (let* ((sh-file-name-handler-p (tramp-sh-file-name-handler-p v))
                 (adb-file-name-handler-p (tramp-adb-file-name-p v))
                 (env (mapcar
                       (lambda (elt)
                         (if (string-search "=" elt) elt #f))
                       (*tramp-remote-process-environment*)))
                 ;; We use as environment the difference to toplevel
                 ;; `process-environment'.
                 (env (let loop ((elt-list (*process-environment*)) (env env))
                        (if (not (pair? elt-list))
                            env
                            (let ((elt (car elt-list)))
                              (if (and (string-search "=" elt)
                                       (not (tramp-local-environment-variable-p elt)))
                                  (loop (cdr elt-list) (cons elt env))
                                  (loop (cdr elt-list) env))))))
                 ;; Add remote path if exists.
                 (env (if sh-file-name-handler-p
                          (let ((remote-path
                                 (string-join (tramp-get-remote-path v) ":")))
                            (if remote-path
                                (setenv-internal env "PATH" remote-path 'keep)
                                env))
                          env))
                 ;; Add HISTFILE if indicated.
                 (env (if sh-file-name-handler-p
                          (let ((override (*tramp-histfile-override*)))
                            (cond
                             ((stringp override)
                              (setenv-internal env "HISTFILE" override 'keep))
                             ((%tramp-nonnil? override)
                              (let* ((env (setenv-internal
                                           env "HISTFILE" "''" 'keep))
                                     (env (setenv-internal
                                           env "HISTSIZE" "0" 'keep)))
                                (setenv-internal env "HISTFILESIZE" "0" 'keep)))
                             (else env)))
                          env))
                 ;; Add TERM.
                 (env (if sh-file-name-handler-p
                          (setenv-internal env "TERM"
                                           (*tramp-terminal-type*) 'keep)
                          env))
                 ;; Add EMACSCLIENT_TRAMP.
                 (env (if (and (*tramp-propagate-emacsclient-tramp*)
                               sh-file-name-handler-p)
                          (setenv-internal
                           env "EMACSCLIENT_TRAMP"
                           (tramp-make-tramp-file-name v 'noloc) 'keep)
                          env))
                 ;; Add INSIDE_EMACS.
                 (env (setenv-internal env "INSIDE_EMACS"
                                       (tramp-inside-emacs) 'keep))
                 (env (mapcar tramp-shell-quote-argument (delq #f env)))
                 ;; Quote command.
                 (command (mapconcat tramp-shell-quote-argument
                                     command " "))
                 ;; Set cwd and environment variables.
                 (command
                  (append
                   (list "cd" (tramp-shell-quote-argument localname)
                         "&&" "(" "env")
                   env (list command ")")))
                 ;; Add remote shell if needed.
                 (command
                  (if (pair? (tramp-get-method-parameter
                              v 'tramp-direct-async))
                      (append
                       (tramp-get-method-parameter v 'tramp-direct-async)
                       (list (string-join command " ")))
                      command))
                 (login-program (tramp-expand-args v 'tramp-login-program))
                 ;; We don't create the temporary file.  In fact, it is
                 ;; just a prefix for the ControlPath option of ssh; the
                 ;; real temporary file has another name, and it is
                 ;; created and protected by ssh.  It is also removed by
                 ;; ssh when the connection is closed.  The temporary
                 ;; file name is cached in the main connection process,
                 ;; therefore we cannot use `tramp-get-connection-process'.
                 (tmpfile
                  (if sh-file-name-handler-p
                      (with-tramp-connection-property
                          (tramp-get-process v) "temp-file"
                        (tramp-compat-make-temp-name))
                      #f))
                 (options
                  (if sh-file-name-handler-p
                      (tramp-ssh-or-plink-options v)
                      #f))
                 (device
                  (if adb-file-name-handler-p
                      (tramp-adb-get-device v)
                      #f))
                 (pta (if (eq? connection-type 'pipe) #f "-t"))
                 (login-args #f)
                 (p #f))
            ;; Command could be too long, for example due to a longish
            ;; PATH.
            (when (and sh-file-name-handler-p
                       (length> (string-join command "")
                                (tramp-get-remote-pipe-buf v)))
              (signal 'error (cons "Command too long:" command)))

            (set! login-args
                  (append
                   (flatten-tree
                    (tramp-get-method-parameter v 'tramp-async-args))
                   (flatten-tree
                    (mapcar
                     (lambda (x) (string-split x " "))
                     (apply tramp-expand-args
                            v 'tramp-login-args #f
                            (list #\h (or host "")
                                  #\u (or user "")
                                  #\p (or port "")
                                  #\c (format-spec
                                       (or options "")
                                       (format-spec-make #\t tmpfile))
                                  #\w "" #\d (or device "")
                                  #\a (or pta "") #\l ""))))))
            ;; Suppress `internal-default-process-sentinel', which is
            ;; set when :sentinel is nil.  (Bug#71049)
            (set! p
                  (make-process
                   ':name name ':buffer buffer
                   ':command (append (list login-program) login-args command)
                   ':coding coding ':noquery noquery
                   ':connection-type connection-type
                   ':filter filter
                   ':sentinel (or sentinel ignore) ':stderr stderr))
            (tramp-post-process-creation p v)
            ;; Query flag is overwritten in
            ;; `tramp-post-process-creation', so we reset it.
            (set-process-query-on-exit-flag p (%tramp-nil? noquery))
            (process-put p 'remote-command orig-command)
            (when (bufferp stderr)
              (tramp-taint-remote-process-buffer stderr))

            p)))))

    (define (tramp-handle-make-symbolic-link
             _target linkname . rest)
      "Like `make-symbolic-link' for Tramp files.
This is the fallback implementation for backends which do not
support symbolic links."
      ;; `tramp.el:5686'.
      (tramp-error
       (tramp-dissect-file-name (expand-file-name linkname))
       'remote-file-error "make-symbolic-link not supported"))

    (define (tramp-handle-memory-info)
      "Like `memory-info' for Tramp files."
      ;; `tramp.el:5695'.
      (let ((result (list 0 0 0 0)))
        (parameterize ((*process-file-side-effects* #f))
          (with-temp-buffer
            (cond
             ;; GNU/Linux.
             ((zerop (process-file "cat" #f (list #t) #f "/proc/meminfo"))
              (goto-char (point-min))
              (when
                  (search-forward-regexp
                   (rx bol "MemTotal:" (* space) (group (+ digit)) (* space) "kB" eol)
                   #f 'noerror)
                (set-car! (nthcdr 0 result) (string-to-number (match-string 1))))
              (goto-char (point-min))
              (when
                  (search-forward-regexp
                   (rx bol "MemFree:" (* space) (group (+ digit)) (* space) "kB" eol)
                   #f 'noerror)
                (set-car! (nthcdr 1 result) (string-to-number (match-string 1))))
              (goto-char (point-min))
              (when
                  (search-forward-regexp
                   (rx bol "SwapTotal:" (* space) (group (+ digit)) (* space) "kB" eol)
                   #f 'noerror)
                (set-car! (nthcdr 2 result) (string-to-number (match-string 1))))
              (goto-char (point-min))
              (when
                  (search-forward-regexp
                   (rx bol "SwapFree:" (* space) (group (+ digit)) (* space) "kB" eol)
                   #f 'noerror)
                (set-car! (nthcdr 3 result) (string-to-number (match-string 1)))))

             ;; BSD.
             ;; https://raw.githubusercontent.com/ocochard/myscripts/master/FreeBSD/freebsd-memory.sh
             ((zerop (process-file "sysctl" #f (list #t) #f "-a"))
              (goto-char (point-min))
              (when
                  (search-forward-regexp
                   (rx bol "hw.pagesize:" (* space) (group (+ digit)) eol)
                   #f 'noerror)
                (let ((pagesize (string-to-number (match-string 1))))
                  (goto-char (point-min))
                  (when
                      (search-forward-regexp
                       (rx bol "vm.stats.vm.v_page_count:" (* space)
                           (group (+ digit)) eol)
                       #f 'noerror)
                    (set-car!
                     (nthcdr 0 result)
                     (/ (* (string-to-number (match-string 1)) pagesize) 1024)))
                  (goto-char (point-min))
                  (when
                      (search-forward-regexp
                       (rx bol "vm.stats.vm.v_free_count:" (* space)
                           (group (+ digit)) eol)
                       #f 'noerror)
                    (set-car!
                     (nthcdr 1 result)
                     (/ (* (string-to-number (match-string 1)) pagesize) 1024)))))
              (erase-buffer)
              (when (zerop (process-file "swapctl" #f (list #t) #f "-sk"))
                (goto-char (point-min))
                (when
                    (search-forward-regexp
                     (rx bol "Total:" (* space)
                         (group (+ digit)) (* space) (group (+ digit)) eol)
                     #f 'noerror)
                  (set-car! (nthcdr 2 result) (string-to-number (match-string 1)))
                  (set-car!
                   (nthcdr 3 result)
                   (- (string-to-number (match-string 1))
                      (string-to-number (match-string 2))))))))

            ;; Return result.
            (unless (equal? result '(0 0 0 0))
              result)))))

    (define (tramp-handle-process-attributes pid)
      "Like `process-attributes' for Tramp files."
      ;; `tramp.el:5773'.  Emacs's `(catch 'result (dolist ...))' is
      ;; `call-with-current-continuation` here.
      (call-with-current-continuation
       (lambda (return)
         (dolist (elt (tramp-get-process-attributes
                       (tramp-dissect-file-name (default-directory))))
           (when (= (cdr (assq 'pid elt)) pid)
             (return elt)))
         #f)))

    (define (tramp-handle-shell-command command . rest)
      "Like `shell-command' for Tramp files."
      ;; `tramp.el:5781'.
      (let* ((output-buffer-arg (if (pair? rest) (car rest) #f))
             (error-buffer-arg (if (and (pair? rest) (pair? (cdr rest)))
                                   (cadr rest)
                                   #f))
             (asynchronous (string-match-p
                            (rx (* blank) "&" (* blank) eos) command))
             (command (%substring command 0 asynchronous))
             (current-buffer-p #f)
             (output-buffer-p output-buffer-arg)
             (output-buffer
              (cond
               ((bufferp output-buffer-arg)
                (set! current-buffer-p
                      (eq? (current-buffer) output-buffer-arg))
                output-buffer-arg)
               ((string? output-buffer-arg)
                (set! current-buffer-p
                      (eq? (buffer-name (current-buffer)) output-buffer-arg))
                (get-buffer-create output-buffer-arg))
               (output-buffer-arg
                (set! current-buffer-p #t)
                (current-buffer))
               (else
                (get-buffer-create
                 (if asynchronous
                     (or shell-command-buffer-name-async
                         "*Async Shell Command*")
                     (or shell-command-buffer-name
                         "*Shell Command Output*"))))))
             (error-buffer
              (cond ((bufferp error-buffer-arg) error-buffer-arg)
                    ((string? error-buffer-arg)
                     (get-buffer-create error-buffer-arg))
                    (else #f)))
             (error-file
              (and error-buffer
                   (with-parsed-tramp-file-name (default-directory) #f
                     (tramp-make-tramp-file-name
                      v (tramp-make-tramp-temp-file v)))))
             (bname (buffer-name output-buffer))
             (p (get-buffer-process output-buffer))
             (dir (default-directory))
             (buffer #f))

        ;; The following code is taken from `shell-command', slightly
        ;; adapted.  Shouldn't it be factored out?
        (when (and (integer? asynchronous) p)
          (cond
           ((eq? (*async-shell-command-buffer*) 'confirm-kill-process)
            ;; If will kill a process, query first.
            (if (yes-or-no-p
                 "A command is running in the default buffer.  Kill it?")
                (kill-process p)
                (tramp-user-error p "Shell command in progress")))
           ((eq? (*async-shell-command-buffer*) 'confirm-new-buffer)
            ;; If will create a new buffer, query first.
            (if (yes-or-no-p
                 "A command is running in the default buffer.  Use a new buffer?")
                (set! output-buffer (generate-new-buffer bname))
                (tramp-user-error p "Shell command in progress")))
           ((eq? (*async-shell-command-buffer*) 'new-buffer)
            ;; It will create a new buffer.
            (set! output-buffer (generate-new-buffer bname)))
           ((eq? (*async-shell-command-buffer*) 'confirm-rename-buffer)
            ;; If will rename the buffer, query first.
            (if (yes-or-no-p
                 "A command is running in the default buffer.  Rename it?")
                (begin
                  (with-current-buffer output-buffer
                    (rename-uniquely))
                  (set! output-buffer (get-buffer-create bname)))
                (tramp-user-error p "Shell command in progress")))
           ((eq? (*async-shell-command-buffer*) 'rename-buffer)
            ;; It will rename the buffer.
            (with-current-buffer output-buffer
              (rename-uniquely))
            (set! output-buffer (get-buffer-create bname)))))

        (unless output-buffer-p
          (with-current-buffer output-buffer
            (set!buffer-default-directory (current-buffer) dir)))

        (set! buffer (if error-file (list output-buffer error-file)
                         output-buffer))

        (with-current-buffer output-buffer
          (when current-buffer-p
            (barf-if-buffer-read-only)
            (push-mark #f #t))
          (shell-command-save-pos-or-erase current-buffer-p))

        (if (integer? asynchronous)
            (parameterize
                ((*tramp-remote-process-environment*
                  (if (natnump (*async-shell-command-width*))
                      (cons (format "COLUMNS=%d"
                                    (*async-shell-command-width*))
                            (*tramp-remote-process-environment*))
                      (*tramp-remote-process-environment*))))
              (set! p (start-file-process-shell-command
                       (buffer-name output-buffer) buffer command))
              (when (process-live-p p)
                ;; Display output.
                (with-current-buffer output-buffer
                  (set-buffer-local-value! (current-buffer) 'mode-line-process
                                           '(":%s"))
                  ;; `boundp` of `async-shell-command-mode` is true here
                  ;; (Emacs 30+ defines it in simple.el); the mode symbol
                  ;; is resolved through the command table, as `%mode-function`
                  ;; does.
                  (unless (eq? (major-mode) async-shell-command-mode)
                    (let ((mode-fn (%mode-function async-shell-command-mode)))
                      (when mode-fn (mode-fn))))
                  (let ((filter (*shell-command-process-filter-function*)))
                    (when filter (set-process-filter p filter)))
                  (set-process-sentinel p shell-command-sentinel)
                  (when error-file
                    (add-function
                     ':after (process-sentinel p)
                     (lambda (_proc _string)
                       (ignore-errors
                         (with-current-buffer error-buffer
                           (insert-file-contents-literally
                            error-file #f #f #f 'replace))
                         (delete-file error-file)))))
                  (if (*async-shell-command-display-buffer*)
                      ;; Display buffer immediately.
                      (display-buffer output-buffer
                                      '(#f (allow-no-window . #t)))
                      ;; Defer displaying buffer until first process output.
                      ;; Use disposable named advice so that the buffer is
                      ;; displayed at most once per process lifetime.
                      (let ((nonce (make-symbol "nonce")))
                        (add-function
                         ':before (process-filter p)
                         (lambda (proc _string)
                           (let ((buf (process-buffer proc)))
                             (when (buffer-live-p buf)
                               (remove-function (process-filter proc)
                                                nonce)
                               (display-buffer
                                buf '(#f (allow-no-window . #t))))))
                         (list (cons 'name nonce)))))))
              ;; Insert error messages if they were separated.
              (when (and error-file (not (process-live-p p)))
                (ignore-errors
                  (with-current-buffer error-buffer
                    (insert-file-contents-literally error-file))
                  (delete-file error-file)))
              p)

            ;; Synchronous case.
            (let ((result (process-file-shell-command command #f buffer)))
              ;; Insert error messages if they were separated.
              (when error-file
                (ignore-errors
                  (with-current-buffer error-buffer
                    (insert-file-contents-literally error-file))
                  (delete-file error-file)))
              (if current-buffer-p
                  ;; This is like exchange-point-and-mark, but doesn't
                  ;; activate the mark.  It is cleaner to avoid activation,
                  ;; even though the command loop would deactivate the mark
                  ;; because we inserted text.
                  (begin
                    (goto-char (let ((pos (mark #t)))
                                 (set-marker (mark-marker) (point)
                                             (current-buffer))
                                 pos))
                    (shell-command-set-point-after-cmd))
                  ;; There's some output, display it.
                  (when (with-current-buffer output-buffer
                          (> (point-max) (point-min)))
                    (display-message-or-buffer output-buffer)))
              result))))

    (define (tramp-handle-start-file-process name buffer program . args)
      "Like `start-file-process' for Tramp files.
BUFFER might be a list, in this case STDERR is separated."
      (make-process
       ':name name
       ':buffer (if (pair? buffer) (car buffer) buffer)
       ':command (and program (cons program args))
       ;; `shell-command' adds an errfile to `buffer'.
       ':stderr (if (pair? buffer) (cadr buffer) #f)
       ':noquery #f
       ':file-handler #t))

    (define (tramp-handle-substitute-in-file-name filename)
      "Like `substitute-in-file-name' for Tramp files.
\"//\" and \"/~\" substitute only in the local filename part."
      ;; Check, whether the local part is a quoted file name.
      (if (file-name-quoted-p filename)
          filename
          ;; First, we must replace environment variables.
          (begin
            (set! filename (tramp-replace-environment-variables filename))
            (with-parsed-tramp-file-name filename #f
              ;; We do not want to replace environment variables, again.
              ;; "//" has a special meaning at the beginning of a file
              ;; name on Cygwin and MS-Windows, we must remove it.
              (parameterize ((*process-environment* '()))
                ;; Ignore in LOCALNAME everything before "//" or "/~".
                (when (string? localname)
                  (if (string-match-p (rx "//" (| "/" "~")) localname)
                      (set! filename
                            (replace-regexp-in-string
                             (rx bos (+ "/")) "/"
                             (substitute-in-file-name localname)))
                      (set! filename
                            (concat (file-remote-p filename)
                                    (replace-regexp-in-string
                                     (rx bos (+ "/")) "/"
                                     ;; We must disable cygwin-mount file name
                                     ;; handlers and alike.
                                     (tramp-run-real-handler
                                      'substitute-in-file-name
                                      (list localname)))))))
                filename)))))

    (define tramp-time-dont-know '(0 0 0 1000))
    ;; ^ `tramp.el:5984' - "An invalid time value, used as \"Don't know\" value."

    (define tramp-time-doesnt-exist '(-1 65535))
    ;; ^ `tramp.el:5987' - "An invalid time value, used as \"Doesn't exist\" value."

    (define (tramp-defined-time time)
      "Return TIME or nil (when TIME is not a time spec)."
      ;; `tramp.el:5990'.
      (if (or (time-equal-p time tramp-time-doesnt-exist)
              (time-equal-p time tramp-time-dont-know))
          #f
          time))

    (define (tramp-handle-set-visited-file-modtime . rest)
      "Like `set-visited-file-modtime' for Tramp files."
      ;; `tramp.el:5996'.
      (let ((time-list (if (pair? rest) (car rest) #f)))
        (unless (buffer-file-name)
          (error "Can't set-visited-file-modtime: buffer `~a' not visiting a file"
                 (buffer-name (current-buffer))))
        (unless time-list
          (parameterize ((*remote-file-name-inhibit-cache* #t))
            (set! time-list
                  (or (file-attribute-modification-time
                       (file-attributes (buffer-file-name)))
                      tramp-time-doesnt-exist))))
        (unless (time-equal-p time-list tramp-time-dont-know)
          (tramp-run-real-handler 'set-visited-file-modtime (list time-list)))))

    (define (tramp-handle-verify-visited-file-modtime . rest)
      "Like `verify-visited-file-modtime' for Tramp files.
At the time `verify-visited-file-modtime' calls this function, we
already know that the buffer is visiting a file and that
`visited-file-modtime' does not return 0.  Do not call this
function directly, unless those two cases are already taken care
of."
      ;; `tramp.el:6010'.
      (let ((buf (if (pair? rest) (car rest) #f)))
        (with-current-buffer (or buf (current-buffer))
          (let ((f (buffer-file-name)))
            ;; There is no file visiting the buffer, or the buffer has no
            ;; recorded last modification time, or there is no established
            ;; connection.
            (if (or (not f)
                    (eqv? (visited-file-modtime) 0)
                    (not (file-remote-p f #f 'connected)))
                #t
                (parameterize ((*remote-file-name-inhibit-cache* #t))
                  (let* ((attr (file-attributes f))
                         (modtime (file-attribute-modification-time attr))
                         (mt (visited-file-modtime)))
                    (cond
                     ;; File exists, and has a known modtime.
                     ((and attr (not (time-equal-p modtime tramp-time-dont-know)))
                      (< (abs (tramp-time-diff modtime mt)) 2))
                     ;; Modtime has the don't know value.
                     (attr #t)
                     ;; If file does not exist, say it is not modified if and
                     ;; only if that agrees with the buffer's record.
                     (else (time-equal-p mt tramp-time-doesnt-exist))))))))))

    (define (tramp-time-diff t1 t2)
      "Return the difference between the two times, in seconds.
T1 and T2 are time values (as returned by `current-time' for example)."
      ;; `tramp.el:7475'.  Placed here with the visited-file-modtime
      ;; handlers that call it, until the Utility section is ported.
      (float-time (time-subtract t1 t2)))

    (define (tramp-handle-write-region
             start end filename append visit lockname mustbenew)
      "Like `write-region' for Tramp files."
      ;; `tramp.el:6041'.
      (tramp-skeleton-write-region
       start end filename append visit lockname mustbenew
       (let ((tmpfile (tramp-compat-make-temp-file filename))
             (modes (tramp-default-file-modes
                     filename (and (eq? mustbenew 'excl) 'nofollow))))
         (when (and append (file-exists-p filename))
           (copy-file filename tmpfile 'ok))
         ;; The permissions of the temporary file should be set.  If
         ;; FILENAME does not exist (eq modes nil) it has been renamed
         ;; to the backup file.  This case `save-buffer' handles
         ;; permissions.
         ;; Ensure that it is still readable.
         (set-file-modes tmpfile (logior (or modes 0) #o0400))
         ;; We say `no-message' here because we don't want the visited
         ;; file modtime data to be clobbered from the temp file.  We
         ;; call `set-visited-file-modtime' ourselves later on.
         (parameterize ((*create-lockfiles* #f))
           (write-region start end tmpfile append 'no-message))
         ;; Now, `last-coding-system-used' has the right value.  Remember it.
         (set! coding-system-used (*last-coding-system-used*))
         (condition-case nil
             (rename-file tmpfile filename 'ok-if-already-exists)
           (error
            (delete-file tmpfile)
            (tramp-error
             v 'file-error "Couldn't write region to `%s'" filename))))))

    (define tramp-stat-marker "/////")
    ;; ^ `tramp.el:6071' - "Marker in stat commands for file attributes."
    ;;   Used in `tramp-sh.el' and `tramp-sudoedit.el'.

    (define tramp-stat-quoted-marker "\\/\\/\\/\\/\\/")
    ;; ^ `tramp.el:6074' - "Quoted marker in stat commands for file attributes."

    (define tramp-gio-events
      '("attribute-changed" "changed" "changes-done-hint"
        "created" "deleted" "moved" "pre-unmount" "unmounted"))
    ;; ^ `tramp.el:6078' - "List of events \"gio monitor\" could send."
    ;;   Used in `tramp-gvfs.el' and `tramp-sh.el'.

    ;; This is the default handler.  tramp-gvfs.el and tramp-sh.el have
    ;; their own one.
    (define (tramp-handle-file-notify-add-watch filename _flags _callback)
      "Like `file-notify-add-watch' for Tramp files."
      ;; `tramp.el:6085'.
      (set! filename (expand-file-name filename))
      (with-parsed-tramp-file-name filename #f
        (tramp-error
         v 'file-notify-error
         "File notification not supported for `%s'" filename)))

    (define (tramp-handle-file-notify-rm-watch proc)
      "Like `file-notify-rm-watch' for Tramp files."
      ;; `tramp.el:6092'.
      ;; The descriptor must be a process object.
      (unless (processp proc)
        (tramp-error proc 'file-notify-error "Not a valid descriptor %S" proc))
      ;; There might be pending output.  Avoid problems with reentrant
      ;; call of Tramp.
      (ignore-errors
        (while (tramp-accept-process-output proc)))
      (tramp-message proc 6 "Kill %S" proc)
      (delete-process proc))

    (define (tramp-handle-file-notify-valid-p proc)
      "Like `file-notify-valid-p' for Tramp files."
      ;; `tramp.el:6104'.
      (and (process-live-p proc)
           ;; Sometimes, the process is still in status `run' when the
           ;; file or directory to be watched is deleted already.
           (with-current-buffer (process-buffer proc)
             (file-exists-p
              (concat (file-remote-p (default-directory))
                      (process-get proc 'tramp-watch-name))))))

    (define (tramp-file-notify-process-sentinel proc event)
      "Call `file-notify-rm-watch'."
      ;; `tramp.el:6114'.
      (unless (process-live-p proc)
        (tramp-message proc 5 "Sentinel called: `%S' `%s'" proc event)
        (file-notify-rm-watch proc)))

    (define (tramp-directory-watched directory)
      "Check, whether a directory is watched."
      ;; `tramp.el:6120'.
      (let ((result #f))
        (dolist (p (process-list) result)
          (set! result
                (or result
                    (and-let* ((dir (process-get p 'tramp-watch-name))
                               ((string-equal
                                 dir (tramp-file-local-name directory))))))))))

    ;;------------------------------------------------------------------
    ;; Functions for establishing connection (`tramp.el:6130')
    ;;------------------------------------------------------------------

    ;; The following functions are actions to be taken when seeing certain
    ;; prompts from the remote host.  See the variable
    ;; `tramp-actions-before-shell' for usage of these functions.

    (define *tramp-process-action-regexp* (make-parameter #f))
    ;; ^ GNU Emacs's `tramp-process-action-regexp' (`tramp.el:6136'):
    ;;   "The regexp used to invoke an action in `tramp-process-one-action'."

    (define (tramp-action-ignore-message proc vec)
      "Ignore the message.
Keep the rest for next check."
      (with-current-buffer (process-buffer proc)
        (tramp-message vec 6 "\n%s" (buffer-string))
        (goto-char (point-min))
        (tramp-check-for-regexp proc (*tramp-process-action-regexp*))
        (replace-match "")
        (tramp-message vec 10 "\n%s" (buffer-string)))
      #f)

    (define (tramp-action-login _proc vec)
      "Send the login name."
      (let ((user (or (tramp-file-name-user vec)
                      (with-tramp-connection-property vec "login-as"
                        (save-window-excursion
                          (pop-to-buffer (tramp-get-connection-buffer vec))
                          ((*read-string-function*) (match-string 0)))))))
        (tramp-message
         vec 6 "\n%s"
         (tramp-get-buffer-string (tramp-get-connection-buffer vec)))
        (tramp-message vec 3 "Sending login name `%s'" user)
        (tramp-send-string vec (concat user (*tramp-local-end-of-line*))))
      #t)

    (define (tramp-action-password proc vec)
      "Query the user for a password."
      (with-current-buffer (process-buffer proc)
        (parameterize ((*case-fold-search* #t))
          ;; Let's check whether a wrong password has been sent already.
          ;; Sometimes, the process returns a new password request
          ;; immediately after rejecting the previous (wrong) one.
          (unless (or (*tramp-password-prompt-not-unique*)
                      (tramp-get-connection-property
                       (tramp-get-connection-property
                        proc "hop-vector"
                        (process-get proc 'tramp-vector))
                       " first-password-request"))
            (tramp-clear-passwd vec))
          (goto-char (point-min))
          (tramp-check-for-regexp proc (*tramp-process-action-regexp*))
          (tramp-message vec 3 "Sending %s" (match-string 1))
          ;; We don't call `tramp-send-string' in order to hide the
          ;; password from the debug buffer and the traces.
          (process-send-string
           proc
           (concat
            (funcall
             (if (*tramp-password-prompt-not-unique*)
                 tramp-read-passwd-without-cache tramp-read-passwd)
             proc)
            (*tramp-local-end-of-line*)))
          ;; Hide password prompt.
          (narrow-to-region (point-max) (point-max))))
      #t)

    (define (tramp-action-otp-password proc vec)
      "Query the user for a one-time password."
      (with-current-buffer (process-buffer proc)
        (parameterize ((*case-fold-search* #t))
          (let ((prompt #f))
            (goto-char (point-min))
            (tramp-check-for-regexp proc (*tramp-process-action-regexp*))
            (set! prompt (concat (string-trim (match-string 1)) " "))
            (tramp-message vec 3 "Sending %s" (match-string 1))
            ;; We don't call `tramp-send-string' in order to hide the
            ;; password from the debug buffer and the traces.
            (process-send-string
             proc
             (concat
              (tramp-read-passwd-without-cache proc prompt)
              (*tramp-local-end-of-line*)))
            ;; Hide password prompt.
            (narrow-to-region (point-max) (point-max)))))
      #t)

    (define-custom *tramp-use-fingerprint* #t
      "Whether fingerprint prompts shall be used for authentication."
      :version "30.2"
      :type 'boolean
      :link '(tramp-info-link :tag "Tramp manual" tramp-use-fingerprint))

    (define (tramp-action-fingerprint proc vec)
      "Query the user for a fingerprint verification.
Interrupt the query if `tramp-use-fingerprint' is nil."
      (with-current-buffer (process-buffer proc)
        (if (*tramp-use-fingerprint*)
            (tramp-action-show-message proc vec)
            (begin
              (interrupt-process proc)
              ;; Hide message.
              (narrow-to-region (point-max) (point-max)))))
      #t)

    (define (tramp-action-succeed _proc _vec)
      "Signal success in finding shell prompt."
      (throw 'tramp-action 'ok))

    (define (tramp-action-permission-denied proc _vec)
      "Signal permission denied."
      (kill-process proc)
      (throw 'tramp-action 'permission-denied))

    (define (tramp-action-yesno proc vec)
      "Ask the user for confirmation using `yes-or-no-p'.
Send \"yes\" to remote process on confirmation, abort otherwise.
See also `tramp-action-yn'."
      (save-window-excursion
        (pop-to-buffer (tramp-get-connection-buffer vec))
        (unless (yes-or-no-p (match-string 0))
          (kill-process proc)
          (throw 'tramp-action 'permission-denied))
        (tramp-message
         vec 6 "\n%s"
         (tramp-get-buffer-string (tramp-get-connection-buffer vec)))
        (tramp-send-string vec (concat "yes" (*tramp-local-end-of-line*))))
      #t)

    (define (tramp-action-yn proc vec)
      "Ask the user for confirmation using `y-or-n-p'.
Send \"y\" to remote process on confirmation, abort otherwise.
See also `tramp-action-yesno'."
      (save-window-excursion
        (pop-to-buffer (tramp-get-connection-buffer vec))
        (unless (y-or-n-p (match-string 0))
          (kill-process proc)
          (throw 'tramp-action 'permission-denied))
        (tramp-message
         vec 6 "\n%s"
         (tramp-get-buffer-string (tramp-get-connection-buffer vec)))
        (tramp-send-string vec (concat "y" (*tramp-local-end-of-line*))))
      #t)

    (define (tramp-action-terminal _proc vec)
      "Tell the remote host which terminal type to use.
The terminal type can be configured with `tramp-terminal-type'."
      (tramp-message vec 5 "Setting `%s' as terminal type."
                     (*tramp-terminal-type*))
      (tramp-message
       vec 6 "\n%s"
       (tramp-get-buffer-string (tramp-get-connection-buffer vec)))
      (tramp-send-string vec (concat (*tramp-terminal-type*)
                                     (*tramp-local-end-of-line*)))
      #t)

    (define (tramp-action-show-message proc vec)
      "Show the user a message for confirmation.
Wait, until the connection buffer changes."
      (with-current-buffer (process-buffer proc)
        (parameterize ((*cursor-in-echo-area* #t)
                       (*set-message-function* #f)
                       (*clear-message-function* #f)
                       (*tramp-dont-suspend-timers* #f))
          (with-tramp-suspended-timers
            (tramp-message vec 6 "\n%s" (buffer-string))
            (goto-char (point-min))
            (tramp-check-for-regexp proc (*tramp-process-action-regexp*))
            (with-temp-message (concat (string-trim (match-string 0)) " ")
              ;; Hide message in buffer.
              (narrow-to-region (point-max) (point-max))
              ;; Wait for new output.
              (while (= (%length (buffer-string)) 0)
                (tramp-accept-process-output proc))))))
      #t)

    (define (tramp-action-confirm-message _proc vec)
      "Return RET in order to confirm the message."
      (tramp-message
       vec 6 "\n%s"
       (tramp-get-buffer-string (tramp-get-connection-buffer vec)))
      (tramp-send-string vec (*tramp-local-end-of-line*))
      #t)

    (define (tramp-action-show-and-confirm-message proc vec)
      "Show the user a message for confirmation.
Wait, until the connection buffer changes."
      (with-current-buffer (process-buffer proc)
        (parameterize ((*cursor-in-echo-area* #t)
                       (*set-message-function* #f)
                       (*clear-message-function* #f)
                       (*tramp-dont-suspend-timers* #f))
          (with-tramp-suspended-timers
            (tramp-message vec 6 "\n%s" (buffer-string))
            (goto-char (point-min))
            (tramp-check-for-regexp proc (*tramp-process-action-regexp*))
            (with-temp-message (concat (string-trim (match-string 0)) " ")
              ;; Hide message in buffer.
              (narrow-to-region (point-max) (point-max))
              ;; Wait for new output.
              (while
                  (not (ignore-error file-error
                         (tramp-wait-for-regexp
                          proc 0.1
                          (rx (| (regexp (*tramp-security-key-confirmed-regexp*))
                                 (regexp (*tramp-security-key-pin-regexp*))
                                 (regexp (*tramp-security-key-timeout-regexp*)))))))
                (when (tramp-check-for-regexp
                       proc (*tramp-security-key-timeout-regexp*))
                  (throw 'tramp-action 'timeout))
                (redisplay 'force))))))
      #t)

    (define (tramp-action-process-alive proc _vec)
      "Check, whether a process has finished."
      (if (process-live-p proc)
          #f
          (begin
            ;; There might be pending output.
            (while (tramp-accept-process-output proc))
            (throw 'tramp-action 'process-died))))

    (define (tramp-action-out-of-band proc vec)
      "Check, whether an out-of-band copy has finished."
      ;; There might be pending output for the exit status.
      (while (tramp-accept-process-output proc))
      (cond
       ((and (not (process-live-p proc))
             (zerop (process-exit-status proc)))
        (tramp-message vec 3 "Process has finished.")
        (throw 'tramp-action 'ok))
       ((or (and (memq (process-status proc) '(stop exit))
                 (not (zerop (process-exit-status proc))))
            (eq? (process-status proc) 'signal))
        ;; `scp' could have copied correctly, but set modes could have
        ;; failed.  This can be ignored.
        (with-current-buffer (process-buffer proc)
          (goto-char (point-min))
          (if (search-forward-regexp
               (*tramp-operation-not-permitted-regexp*) #f #t)
              (begin
                (tramp-message vec 5 "'set mode' error ignored.")
                (tramp-message vec 3 "Process has finished.")
                (throw 'tramp-action 'ok))
              (begin
                (tramp-message vec 3 "Process has died.")
                (throw 'tramp-action 'out-of-band-failed)))))
       (else #f)))

    ;; The action symbols of Emacs's `funcall' go through the obarray;
    ;; here the action functions are registered under their Emacs names.
    (define %tramp-action-functions (make-hash-table))

    (define (tramp-register-action-function! action function)
      "Register FUNCTION as the action named by symbol ACTION."
      (hashq-set! %tramp-action-functions action function))

    (define (%tramp-action-function action)
      (cond
       ((procedure? action) action)
       ((and (symbol? action)
             (hashq-ref %tramp-action-functions action))
        (hashq-ref %tramp-action-functions action))
       (else (error "Void function: ~a" action))))

    (tramp-register-action-function! 'tramp-action-ignore-message
                                    tramp-action-ignore-message)
    (tramp-register-action-function! 'tramp-action-login
                                    tramp-action-login)
    (tramp-register-action-function! 'tramp-action-password
                                    tramp-action-password)
    (tramp-register-action-function! 'tramp-action-otp-password
                                    tramp-action-otp-password)
    (tramp-register-action-function! 'tramp-action-fingerprint
                                    tramp-action-fingerprint)
    (tramp-register-action-function! 'tramp-action-succeed
                                    tramp-action-succeed)
    (tramp-register-action-function! 'tramp-action-permission-denied
                                    tramp-action-permission-denied)
    (tramp-register-action-function! 'tramp-action-yesno
                                    tramp-action-yesno)
    (tramp-register-action-function! 'tramp-action-yn
                                    tramp-action-yn)
    (tramp-register-action-function! 'tramp-action-terminal
                                    tramp-action-terminal)
    (tramp-register-action-function! 'tramp-action-show-message
                                    tramp-action-show-message)
    (tramp-register-action-function! 'tramp-action-confirm-message
                                    tramp-action-confirm-message)
    (tramp-register-action-function! 'tramp-action-show-and-confirm-message
                                    tramp-action-show-and-confirm-message)
    (tramp-register-action-function! 'tramp-action-process-alive
                                    tramp-action-process-alive)
    (tramp-register-action-function! 'tramp-action-out-of-band
                                    tramp-action-out-of-band)

    (define (%tramp-pattern-value symbol)
      ;; The pattern variable's value: a `define-custom` option in this
      ;; tree is a starred parameter, while Emacs's action table names
      ;; it by its bare symbol (`tramp-login-prompt-regexp'),
      ;; `symbol-value' there.  Try the bare name and the starred one.
      (cond
       ((eq? symbol 'tramp-process-action-regexp)
        (*tramp-process-action-regexp*))
       ((and (symbol? symbol) (get symbol 'custom-reader))
        ((get symbol 'custom-reader) symbol))
       ((and (symbol? symbol)
             (get (string->symbol
                   (concat "*" (symbol->string symbol) "*"))
                  'custom-reader))
        (let ((starred (string->symbol
                        (concat "*" (symbol->string symbol) "*"))))
          ((get starred 'custom-reader) starred)))
       (else (error "Void variable: ~a" symbol))))

    ;;------------------------------------------------------------------
    ;; Functions for processing the actions (`tramp.el:6360')
    ;;------------------------------------------------------------------

    (define (tramp-process-one-action proc vec actions)
      "Wait for output from the shell and perform one action.
See `tramp-process-actions' for the format of ACTIONS."
      (parameterize ((*case-fold-search* #t)
                     (*tramp-process-action-regexp* #f))
        (let ((found #f)
              (todo '())
              (item #f)
              (pattern #f)
              (action #f))
          (while (not found)
            ;; Reread output once all actions have been performed.
            ;; Obviously, the output was not complete.
            (while (tramp-accept-process-output proc))
            ;; Remove ANSI control escape sequences.
            (with-current-buffer (tramp-get-connection-buffer vec)
              (goto-char (point-min))
              (while (search-forward-regexp
                      ansi-color-control-seq-regexp #f #t)
                (replace-match "")))
            (set! todo actions)
            (while (pair? todo)
              (set! item (pop todo))
              (*tramp-process-action-regexp*
               (%tramp-pattern-value (nth 0 item)))
              (set! pattern
                    (rx (group (regexp (*tramp-process-action-regexp*))) eos))
              (set! action (nth 1 item))
              (tramp-message
               vec 5 "Looking for regexp \"%s\" from remote shell" pattern)
              (when (tramp-check-for-regexp proc pattern)
                (tramp-message
                 vec 5 "Call `%s'"
                 (if (symbol? action) (symbol-name action) action))
                (set! found (funcall (%tramp-action-function action)
                                     proc vec)))))
          found)))

    (define (tramp-process-actions proc vec pos actions . rest)
      "Perform ACTIONS until success or TIMEOUT.
PROC and VEC indicate the remote connection to be used.  POS, if
set, is the starting point of the region to be deleted in the
connection buffer.

ACTIONS is a list of (PATTERN ACTION).  The PATTERN should be a
symbol, a variable.  The value of this variable gives the regular
expression to search for.  Note that the regexp must match at the
end of the buffer, \"\\'\" is implicitly appended to it.

The ACTION should also be a symbol, but a function.  When the
corresponding PATTERN matches, the ACTION function is called.

An ACTION function has two arguments (PROC VEC).  If it returns
nil, nothing has been done, and the next action shall be called.
A non-nil return value indicates that the process output has been
consumed, and new output shall be retrieved, before starting to
process all ACTIONs, again.  The same happens after calling the
last ACTION.

If an action determines, that all processing has been done (e.g.,
because the shell prompt has been detected), it shall throw a
result.  The symbol `ok' means that all ACTIONs have been
performed successfully.  Any other value means an error."
      ;; Enable `auth-source', unless "emacs -Q" has been called.  We must
      ;; use the "hop-vector" property in case we have several hops.
      (let ((timeout (if (pair? rest) (car rest) #f)))
        (tramp-set-connection-property
         (tramp-get-connection-property
          proc "hop-vector" (process-get proc 'tramp-vector))
         " first-password-request" (*tramp-cache-read-persistent-data*))
        (save-restriction
          (with-tramp-progress-reporter
              proc 3 "Waiting for prompts from remote shell"
            (let ((exit #f))
              (parameterize ((*enable-recursive-minibuffers* #t))
                (with-tramp-timeout (timeout (set! exit 'timeout))
                  (while (not exit)
                    (set! exit
                          (catch 'tramp-action
                            (lambda ()
                              (tramp-process-one-action proc vec actions))
                            (lambda (key . args)
                              (if (pair? args) (car args) #t)))))))
              (with-current-buffer (tramp-get-connection-buffer vec)
                (widen)
                (tramp-message vec 6 "\n%s" (buffer-string)))
              (if (eq? exit 'ok)
                  (ignore-errors
                    (when (functionp tramp-password-save-function)
                      (funcall tramp-password-save-function)
                      (set! tramp-password-save-function #f)))
                  ;; Not successful.
                  (begin
                    (tramp-clear-passwd vec)
                    (delete-process proc)
                    (tramp-error-with-buffer
                     (tramp-get-connection-buffer vec) vec 'remote-file-error
                     (cond
                      ((eq? exit 'permission-denied) "Permission denied")
                      ((eq? exit 'out-of-band-failed)
                       (format-message
                        "Copy failed, see buffer `%s' for details"
                        (tramp-get-connection-buffer vec)))
                      ((eq? exit 'process-died)
                       (substitute-command-keys
                        (concat
                         "Tramp failed to connect.  If this happens repeatedly, try\n"
                         "    `\\[tramp-cleanup-this-connection]'")))
                      ((eq? exit 'timeout)
                       (format-message
                        "Timeout reached, see buffer `%s' for details"
                        (tramp-get-connection-buffer vec)))
                      (else "Login failed"))))))
            (when (number? pos)
              (with-current-buffer (tramp-get-connection-buffer vec)
                (parameterize ((*inhibit-read-only* #t))
                  (delete-region pos (point)))))))))

    ;;------------------------------------------------------------------
    ;; Utility functions (`tramp.el:6463')
    ;;------------------------------------------------------------------

    ;; In Emacs, there is some concurrency due to timers.  If a timer
    ;; interrupts Tramp and wishes to use the same connection buffer as
    ;; the "main" Emacs, then garbage might occur in the connection
    ;; buffer.  Therefore, we need to make sure that a timer does not use
    ;; the same connection buffer as the "main" Emacs.  We lock each
    ;; connection process separately by a connection property.

    (define-syntax with-tramp-locked-connection
      ;; "Lock PROC for other communication, and run BODY.
      ;; Mostly useful to protect BODY from being interrupted by timers."
      (syntax-rules ()
        ((_ proc body ...)
         (if (tramp-get-connection-property proc "locked")
             ;; Be kind for old versions of Emacs.
             (if (memq 'remote-file-error (debug-ignored-errors))
                 (throw 'non-essential 'non-essential)
                 (tramp-error
                  proc 'remote-file-error "Forbidden reentrant call of Tramp"))
             (with-tramp-suspended-timers
               (dynamic-wind
                 (lambda () #f)
                 (lambda ()
                   (tramp-set-connection-property proc "locked" #t)
                   body ...)
                 (lambda ()
                   (tramp-flush-connection-property proc "locked"))))))))

    (define (tramp-accept-process-output proc)
      "Like `accept-process-output' for Tramp processes.
This is needed in order to hide `last-coding-system-used', which is set
for process communication also.
If the user quits via `C-g', it is propagated up to `tramp-file-name-handler'."
      ;; There could be other processes which use the same socket for
      ;; communication.  This could block the output for the current
      ;; process.  Read such output first.  (Bug#61350)
      ;; The process property isn't set anymore due to Bug#62194.
      (when-let* (((process-get proc 'tramp-shared-socket))
                  (v (process-get proc 'tramp-vector)))
        (dolist (p (delq proc (process-list)))
          (when (tramp-file-name-equal-p v (process-get p 'tramp-vector))
            (with-tramp-suspended-timers
              (with-local-quit (accept-process-output p 0 #f #t))))))

      (with-current-buffer (process-buffer proc)
        (parameterize ((*inhibit-read-only* #t)
                       (*last-coding-system-used* #f))
          (let ((result #f))
            ;; This must be protected by the "locked" property.
            (with-tramp-locked-connection proc
              ;; JUST-THIS-ONE is set due to Bug#12145.  `with-local-quit'
              ;; returns t in order to report success.
              (if (with-local-quit
                    (begin
                      (set! result (accept-process-output proc 0 #f #t))
                      #t))
                  (tramp-message
                   proc 10 "%S %S %s\n%s"
                   proc (process-status proc) result (buffer-string))
                  ;; Propagate quit.
                  (keyboard-quit)))
            result))))

    (define (tramp-search-regexp regexp)
      "Search for REGEXP backwards, starting at point-max.
If found, set point to the end of the occurrence found, and return point.
Otherwise, return nil."
      (goto-char (point-max))
      ;; We restrict ourselves to the last 256 characters.  There were
      ;; reports of a shell command "git ls-files -zco --exclude-standard"
      ;; with 85k files involved, which has blocked Tramp forever.
      (search-backward-regexp
       regexp (max (point-min) (- (point) 256)) 'noerror))

    (define (tramp-check-for-regexp proc regexp)
      "Check, whether REGEXP is contained in process buffer of PROC.
Erase echoed commands if exists."
      (with-current-buffer (process-buffer proc)
        (goto-char (point-min))

        ;; Check whether we need to remove echo output.  The max length of
        ;; the echo mark regexp is taken for search.  We restrict the
        ;; search for the second echo mark to PIPE_BUF characters.
        (when (and (tramp-get-connection-property proc "check-remote-echo")
                   (search-forward-regexp
                    tramp-echoed-echo-mark-regexp
                    (+ (point) (* 5 tramp-echo-mark-marker-length)) #t))
          (let ((begin (match-beginning 0)))
            (when
                (search-forward-regexp
                 tramp-echoed-echo-mark-regexp
                 (+ (point) (tramp-get-connection-property
                             proc "pipe-buf" 4096)) #t)
              ;; Discard echo from remote output.
              (tramp-flush-connection-property proc "check-remote-echo")
              (tramp-message proc 5 "echo-mark found")
              (forward-line 1)
              (delete-region begin (point))
              (goto-char (point-min)))))

        (when (or (not (tramp-get-connection-property
                        proc "check-remote-echo"))
                  ;; Sometimes, the echo string is suppressed on the
                  ;; remote side.
                  (not (string-equal
                        (substring-no-properties
                         tramp-echo-mark-marker
                         0 (min tramp-echo-mark-marker-length
                                (- (point-max) 1)))
                        (buffer-substring-no-properties
                         (point-min)
                         (min (+ (point-min) tramp-echo-mark-marker-length)
                              (point-max))))))
          ;; No echo to be handled, now we can look for the regexp.
          ;; Sometimes, lines are much too long, and we run into a "Stack
          ;; overflow in regexp matcher".  For example, //DIRED// lines of
          ;; directory listings with some thousand files.  Therefore, we
          ;; look from the end.
          (tramp-search-regexp regexp))))

    (define (tramp-wait-for-regexp proc timeout regexp)
      "Wait for a REGEXP to appear from process PROC within TIMEOUT seconds.
Expects the output of PROC to be sent to the current buffer.  Returns
the string that matched, or nil.  Waits indefinitely if TIMEOUT is
nil."
      (let ((found (tramp-check-for-regexp proc regexp)))
        (with-tramp-timeout (timeout)
          (while (not found)
            ;; This is needed to yield the CPU, otherwise we'll see 100% CPU
            ;; load.
            (sit-for 0 'nodisp)
            (tramp-accept-process-output proc)
            (unless (process-live-p proc)
              (tramp-error-with-buffer
               #f proc 'remote-file-error "Process has died"))
            (set! found (tramp-check-for-regexp proc regexp))))
        ;; The process could have timed out, for example due to session
        ;; timeout of sudo.  The process buffer does not exist any longer
        ;; then.
        (ignore-errors
          (tramp-message
           proc 6 "%S\n%s" proc
           (tramp-get-buffer-string (process-buffer proc))))
        (unless found
          (if timeout
              (tramp-error
               proc 'remote-file-error
               "[[Regexp `%s' not found in %d secs]]" regexp timeout)
              (tramp-error
               proc 'remote-file-error
               "[[Regexp `%s' not found]]" regexp)))
        found))

    ;; It seems that Tru64 Unix does not like it if long strings are sent
    ;; to it in one go.  (This happens when sending the Perl
    ;; `file-attributes' implementation, for instance.)  Therefore, we
    ;; have this function which sends the string in chunks.
    (define (tramp-send-string vec string)
      "Send the STRING via connection VEC.

The STRING is expected to use Unix line-endings, but the lines sent to
the remote host use line-endings as defined in the variable
`tramp-rsh-end-of-line'.  The communication buffer is erased before sending."
      (let* ((p (tramp-get-connection-process vec))
             (chunksize (tramp-get-connection-property p "chunksize")))
        (unless p
          (tramp-error
           vec 'remote-file-error
           "Can't send string to remote host -- not logged in"))
        (tramp-set-connection-property p "last-cmd-time" (current-time))
        (tramp-message vec 10 "%s" string)
        (with-current-buffer (tramp-get-connection-buffer vec)
          ;; Clean up the buffer.  We cannot call `erase-buffer' because
          ;; narrowing might be in effect.
          (parameterize ((*inhibit-read-only* #t))
            (delete-region (point-min) (point-max)))
          ;; Replace "\n" by `tramp-rsh-end-of-line'.
          (set! string (string-replace "\n" (*tramp-rsh-end-of-line*) string))
          (unless (or (string-empty-p string)
                      (string-equal (%substring string -1)
                                    (*tramp-rsh-end-of-line*)))
            (set! string (concat string (*tramp-rsh-end-of-line*))))
          ;; This must be protected by the "locked" property.
          (with-tramp-locked-connection p
            ;; Send the string.
            (with-local-quit
              (if (and chunksize (not (zerop chunksize)))
                  (let ((pos 0)
                        (end (%length string)))
                    (while (< pos end)
                      (tramp-message
                       vec 10 "Sending chunk from %s to %s"
                       pos (min (+ pos chunksize) end))
                      (process-send-string
                       p (substring string pos (min (+ pos chunksize) end)))
                      (set! pos (+ pos chunksize))))
                  (process-send-string p string)))))))

    (define (tramp-process-sentinel proc event)
      "Flush file caches and remove shell prompt.
Set exit status of PROC as connection property \" process-exit-status\"."
      (if (process-live-p proc)
          #f
          (let ((vec (process-get proc 'tramp-vector))
                (buf (process-buffer proc))
                (prompt (tramp-get-connection-property proc "prompt")))
            (when vec
              (tramp-message
               vec 5 "Sentinel called: `%S' event: `%s' status: %s"
               proc event (process-exit-status proc))
              (tramp-flush-connection-properties proc)
              (tramp-flush-directory-properties vec "/")
              ;; Sometimes, the process has been deleted already before we
              ;; can retrieve the exit status.
              (tramp-set-connection-property
               vec " process-exit-status" (process-exit-status proc)))
            (when (buffer-live-p buf)
              (with-current-buffer buf
                (when (and prompt
                           (tramp-search-regexp (rx (literal prompt))))
                  (delete-region (point) (point-max)))))
            #f)))

    (define (tramp-get-inode vec)
      "Return the virtual inode number.
If it doesn't exist, generate a new one."
      (with-tramp-file-property vec (tramp-file-name-localname vec) "inode"
        (begin
          (set! tramp-inodes (+ tramp-inodes 1))
          tramp-inodes)))

    (define (tramp-get-device vec)
      "Return the virtual device number.
If it doesn't exist, generate a new one."
      (with-tramp-connection-property (tramp-get-connection-process vec)
          "device"
        (begin
          (set! tramp-devices (+ tramp-devices 1))
          (cons -1 tramp-devices))))

    ;;------------------------------------------------------------------
    ;; Password helpers, defined later in tramp.el (`tramp.el:7387'),
    ;; placed here with the actions that call them until the rest of the
    ;; Utility section is ported.
    ;;------------------------------------------------------------------

    (define (tramp-read-passwd proc . rest)
      "Read a password from user (compat function).
Consults the auth-source package."
      (let ((prompt (if (pair? rest) (car rest) #f)))
        (call-with-buffer-local
         'default-directory tramp-compat-temporary-file-directory
         (lambda ()
           (parameterize ((*case-fold-search* #t))
             (let* ((vec (process-get proc 'tramp-vector))
                    (hop-vec (tramp-get-connection-property
                              proc "hop-vector" vec))
                    (pw-vec (tramp-get-connection-property
                             proc "pw-vector" hop-vec))
                    (key (tramp-make-tramp-file-name pw-vec 'noloc))
                    (method (tramp-file-name-method pw-vec))
                    (user-domain
                     (or (tramp-file-name-user-domain pw-vec)
                         (tramp-get-connection-property pw-vec "login-as")))
                    (host-port (tramp-file-name-host-port pw-vec))
                    (pw-prompt
                     (string-trim-left
                      (or prompt
                          (with-current-buffer (process-buffer proc)
                            (tramp-check-for-regexp
                             proc (*tramp-password-prompt-regexp*))
                            (if (string-match-p "passphrase" (match-string 1))
                                (match-string 0)
                                (format "%s for %s "
                                        (capitalize (match-string 1))
                                        key))))))
                    ;; If there is no user name, `:create' triggers to
                    ;; ask for.  We suppress it.
                    (pw-spec (list ':max 1 ':user user-domain ':host host-port
                                   ':port method
                                   ':require (cons ':secret
                                                   (and user-domain '(:user)))
                                   ':create (and user-domain #t)))
                    (auth-sources
                     (let ((buf (process-buffer proc)))
                       (cond
                        ((and buf (local-variable-p 'auth-sources buf))
                         (buffer-local-value buf 'auth-sources))
                        ((and buf (local-variable-p '*auth-sources* buf))
                         (buffer-local-value buf '*auth-sources*))
                        (else (*auth-sources*)))))
                    (auth-info #f)
                    (auth-passwd #f))
               (parameterize
                   ((*auth-source-creation-prompts*
                     (list (cons 'secret pw-prompt)))
                    (*auth-sources* auth-sources)
                    (*tramp-dont-suspend-timers* #f))
                 (dynamic-wind
                   (lambda () #f)
                   (lambda ()
                     (begin
                       (set! tramp-password-save-function #f)
                       (or
                        ;; See if `auth-sources' contains something useful.
                        (ignore-errors
                          (and (tramp-get-connection-property
                                hop-vec " first-password-request")
                               (begin
                                 (set! auth-info
                                       (car (apply auth-source-search pw-spec)))
                                 (set! tramp-password-save-function
                                       (plist-get auth-info ':save-function))
                                 (set! auth-passwd
                                       (tramp-compat-auth-info-password
                                        auth-info))
                                 auth-passwd)))
                        ;; Try the password cache.
                        ;; Starting with Emacs 31.1, this isn't needed
                        ;; anymore.
                        (with-tramp-suspended-timers
                          (begin
                            (set! auth-passwd
                                  (password-read
                                   pw-prompt
                                   (auth-source-format-cache-entry pw-spec)))
                            (when (*auth-source-do-cache*)
                              (set! tramp-password-save-function
                                    (lambda ()
                                      (password-cache-add
                                       (auth-source-format-cache-entry pw-spec)
                                       auth-passwd))))
                            auth-passwd)))))
                   (lambda ()
                     ;; Remember the values.
                     (tramp-set-connection-property hop-vec " pw-spec" pw-spec)
                     (tramp-set-connection-property
                      hop-vec " first-password-request" #f))))))))))

    (define (tramp-read-passwd-without-cache proc . rest)
      "Read a password from user (compat function)."
      (let ((prompt (if (pair? rest) (car rest) #f)))
        ;; We suspend the timers while reading the password.
        (parameterize ((*tramp-dont-suspend-timers* #f))
          (with-tramp-suspended-timers
            (password-read
             (or prompt
                 (with-current-buffer (process-buffer proc)
                   (tramp-check-for-regexp
                    proc (*tramp-password-prompt-regexp*))
                   (match-string 0))))))))

    (define (tramp-clear-passwd vec)
      "Clear password cache for connection related to VEC."
      (let ((hops (reverse (tramp-compute-multi-hops vec))))
        (when-let* ((hop (and (pair? (cdr hops)) (cadr hops))))
          ;; Clear also the passwords of the hops.
          (tramp-clear-passwd hop)))
      (when-let* ((pw-spec (tramp-get-connection-property vec " pw-spec")))
        (auth-source-forget pw-spec)))

    ;;------------------------------------------------------------------
    ;; Helpers defined later in tramp.el that the common handlers above
    ;; call (`tramp.el:6682', `:6703', `:6877', `:7035', `:7044',
    ;; `:7054', `:7064').  They are placed here with the common handlers
    ;; until the Utility section is ported.
    ;;--------------------------------------------------------------

    (define (tramp-get-remote-tmpdir vec)
      "Return directory for temporary files on the remote host identified by VEC."
      (with-tramp-connection-property (tramp-get-process vec) "remote-tmpdir"
        (let ((dir (tramp-make-tramp-file-name
                    vec (tramp-get-method-parameter vec 'tramp-tmpdir "/tmp"))))
          (or (and (file-directory-p dir) (file-writable-p dir)
                   (tramp-file-local-name dir))
              (tramp-error vec 'file-error
                           "Directory %s not accessible" dir))
          dir)))

    (define (tramp-make-tramp-temp-name vec)
      "Generate a temporary file name on the remote host identified by VEC."
      (make-temp-name
       (expand-file-name tramp-temp-name-prefix
                         (tramp-get-remote-tmpdir vec))))

    (define (tramp-make-tramp-temp-file vec)
      "Create a temporary file on the remote host identified by VEC.
Return the local name of the temporary file."
      ;; The Emacs `cl-letf' of tramp-remote-acl-p and friends has no
      ;; counterpart here: ACL/SELinux handler functions are not ported.
      (tramp-file-local-name
       (make-temp-file
        (expand-file-name tramp-temp-name-prefix
                          (tramp-get-remote-tmpdir vec)))))

    (define (tramp-unquote-shell-quote-argument s)
      "Remove quotation prefix \"/:\" from string S, and quote it then for shell."
      (shell-quote-argument (file-name-unquote s 'top)))

    (define (tramp-shell-quote-argument s)
      "Similar to `shell-quote-argument', but groks newlines.
Only works for Bourne-like shells."
      (let ((result (tramp-unquote-shell-quote-argument s)))
        (when (and (>= (string-length result) 2)
                   (string=? (substring result 0 2) "\\~"))
          (set! result (substring result 1)))
        (replace-regexp-in-string
         (rx "\\" (literal (*tramp-rsh-end-of-line*)))
         (format "'%s'" (*tramp-rsh-end-of-line*))
         result)))

    (define (tramp-local-host-p vec)
      "Return t if this points to the local host, nil otherwise.
This handles also chrooted environments, which are not regarded as
local."
      (let ((host (tramp-file-name-host vec))
            (port (tramp-file-name-port vec)))
        (and
         (stringp (*tramp-local-host-regexp*))
         (stringp host)
         (string-match-p (*tramp-local-host-regexp*) host)
         ;; A port is an indication for an ssh tunnel or alike.
         (%tramp-nil? port)
         ;; The method shall be applied to one of the shell file name
         ;; handlers.  `tramp-local-host-p' is also called for "smb" and
         ;; alike, where it must fail.
         (tramp-sh-file-name-handler-p vec)
         ;; Direct actions aren't possible for encrypted directories
         ;; (tramp-crypt is not ported).
         ;; The local temp directory must be writable for the other
         ;; user.
         (file-writable-p
          (tramp-make-tramp-file-name
           vec tramp-compat-temporary-file-directory))
         ;; On some systems, chown runs only for root.
         (or (zerop (file-user-uid))
             (= (tramp-get-remote-uid vec 'integer)
                tramp-root-id-integer)))))

    (define (tramp-equal-remote file1 file2)
      "Check, whether the remote parts of FILE1 and FILE2 are identical.
The check depends on method, user and host name of the files.  If
one of the components is missing, the default values are used.
The local file name parts of FILE1 and FILE2 are not taken into
account."
      (or (and (%tramp-nil? (tramp-tramp-file-p file1))
               (%tramp-nil? (tramp-tramp-file-p file2)))
          (and (tramp-tramp-file-p file1)
               (tramp-tramp-file-p file2)
               (string-equal (file-remote-p file1) (file-remote-p file2)))))

    (define (tramp-mode-string-to-int mode-string)
      "Convert a ten-letter \"drwxrwxrwx\"-style MODE-STRING into mode bits."
      (parameterize ((*case-fold-search* #f))
        (let ((owner-read (aref mode-string 1))
              (owner-write (aref mode-string 2))
              (owner-execute-or-setid (aref mode-string 3))
              (group-read (aref mode-string 4))
              (group-write (aref mode-string 5))
              (group-execute-or-setid (aref mode-string 6))
              (other-read (aref mode-string 7))
              (other-write (aref mode-string 8))
              (other-execute-or-sticky (aref mode-string 9)))
          (logior
           (cond
            ((= owner-read (char->integer #\r)) #o400)
            ((= owner-read (char->integer #\-)) 0)
            (else (error "Second char `~a' must be one of `r-'"
                         (integer->char owner-read))))
           (cond
            ((= owner-write (char->integer #\w)) #o200)
            ((= owner-write (char->integer #\-)) 0)
            (else (error "Third char `~a' must be one of `w-'"
                         (integer->char owner-write))))
           (cond
            ((= owner-execute-or-setid (char->integer #\x)) #o100)
            ((= owner-execute-or-setid (char->integer #\S)) #o4000)
            ((= owner-execute-or-setid (char->integer #\s)) #o4100)
            ((= owner-execute-or-setid (char->integer #\-)) 0)
            (else (error "Fourth char `~a' must be one of `xsS-'"
                         (integer->char owner-execute-or-setid))))
           (cond
            ((= group-read (char->integer #\r)) #o40)
            ((= group-read (char->integer #\-)) 0)
            (else (error "Fifth char `~a' must be one of `r-'"
                         (integer->char group-read))))
           (cond
            ((= group-write (char->integer #\w)) #o20)
            ((= group-write (char->integer #\-)) 0)
            (else (error "Sixth char `~a' must be one of `w-'"
                         (integer->char group-write))))
           (cond
            ((= group-execute-or-setid (char->integer #\x)) #o10)
            ((= group-execute-or-setid (char->integer #\S)) #o2000)
            ((= group-execute-or-setid (char->integer #\s)) #o2010)
            ((= group-execute-or-setid (char->integer #\-)) 0)
            (else (error "Seventh char `~a' must be one of `xsS-'"
                         (integer->char group-execute-or-setid))))
           (cond
            ((= other-read (char->integer #\r)) #o4)
            ((= other-read (char->integer #\-)) 0)
            (else (error "Eighth char `~a' must be one of `r-'"
                         (integer->char other-read))))
           (cond
            ((= other-write (char->integer #\w)) #o2)
            ((= other-write (char->integer #\-)) 0)
            (else (error "Ninth char `~a' must be one of `w-'"
                         (integer->char other-write))))
           (cond
            ((= other-execute-or-sticky (char->integer #\x)) #o1)
            ((= other-execute-or-sticky (char->integer #\T)) #o1000)
            ((= other-execute-or-sticky (char->integer #\t)) #o1001)
            ((= other-execute-or-sticky (char->integer #\-)) 0)
            (else (error "Tenth char `~a' must be one of `xtT-'"
                         (integer->char other-execute-or-sticky))))))))

    (define (tramp-check-cached-permissions vec access . rest)
      "Check `file-attributes' caches for VEC.
Return t if according to the cache access type ACCESS is known to be
granted, if `tramp-use-file-attributes' mandates this.  If FORCE is
non-nil, use connection property \"file-attributes\" mandatory."
      (let ((force (if (pair? rest) (car rest) #f)))
        (let ((offset (cond
                       ((char=? access #\r) 1)
                       ((char=? access #\w) 2)
                       ((char=? access #\x) 3)
                       ((char=? access #\s) 3)
                       ((char=? access #\t) 3)
                       (else #f))))
          (if (and offset
                   (or (%tramp-nonnil? force) (tramp-use-file-attributes vec)))
              (let ((file-attr (file-attributes (tramp-make-tramp-file-name vec))))
                (if (and (%tramp-nonnil? file-attr)
                         (not (stringp (file-attribute-type file-attr))))
                    (let ((remote-uid (tramp-get-remote-uid vec 'integer))
                          (remote-gid (tramp-get-remote-gid vec 'integer)))
                      (if (and (%tramp-nonnil? remote-uid)
                               (%tramp-nonnil? remote-gid))
                          (let ((mode (file-attribute-modes file-attr)))
                            (or
                             ;; World accessible.
                             (char=? access (integer->char (aref mode (+ offset 6))))
                             ;; User accessible and owned by user.
                             (and
                              (char=? access (integer->char (aref mode offset)))
                              (or (equal? remote-uid tramp-root-id-integer)
                                  (equal? remote-uid tramp-unknown-id-integer)
                                  (equal? remote-uid
                                          (file-attribute-user-id file-attr))
                                  (equal? tramp-unknown-id-integer
                                          (file-attribute-user-id file-attr))))
                             ;; Group accessible and owned by user's
                             ;; principal group.
                             (and
                              (char=? access
                                      (integer->char (aref mode (+ offset 3))))
                              (or (equal? remote-gid tramp-root-id-integer)
                                  (equal? remote-gid tramp-unknown-id-integer)
                                  (equal? remote-gid
                                          (file-attribute-group-id file-attr))
                                  (equal? tramp-unknown-id-integer
                                          (file-attribute-group-id file-attr))))
                             ;; Group accessible and owned by user's
                             ;; secondary group.
                             (and
                              (char=? access
                                      (integer->char (aref mode (+ offset 3))))
                              (member (file-attribute-group-id file-attr)
                                      (tramp-get-remote-groups vec 'integer)))))
                          #f))
                    #f))
              #f))))

    (define (tramp-get-home-directory vec . rest)
      "The remote home directory for connection VEC as local file name.
If USER is a string, return its home directory instead of the
user identified by VEC.  If there is no user specified in either
VEC or USER, or if there is no home directory, return nil."
      (let ((user (if (pair? rest) (car rest) #f)))
        (and (tramp-file-name-p vec)
             (with-tramp-connection-property vec (concat "~" user)
               (tramp-file-name-handler 'tramp-get-home-directory vec user)))))

    (define (tramp-get-remote-uid vec id-format)
      "The uid of the remote connection VEC, in ID-FORMAT.
ID-FORMAT valid values are `string' and `integer'."
      (or (and (tramp-file-name-p vec)
               (with-tramp-connection-property vec
                   (format "uid-%s" id-format)
                 (tramp-file-name-handler
                  'tramp-get-remote-uid vec id-format)))
          ;; Ensure there is a valid result.
          (and (eq? id-format 'integer) tramp-unknown-id-integer)
          (and (eq? id-format 'string) tramp-unknown-id-string)))

    (define (tramp-get-remote-gid vec id-format)
      "The gid of the remote connection VEC, in ID-FORMAT.
ID-FORMAT valid values are `string' and `integer'."
      (or (and (tramp-file-name-p vec)
               (with-tramp-connection-property vec
                   (format "gid-%s" id-format)
                 (tramp-file-name-handler
                  'tramp-get-remote-gid vec id-format)))
          ;; Ensure there is a valid result.
          (and (eq? id-format 'integer) tramp-unknown-id-integer)
          (and (eq? id-format 'string) tramp-unknown-id-string)))

    (define (tramp-get-remote-groups vec id-format)
      "The list of groups of the remote connection VEC, in ID-FORMAT.
ID-FORMAT valid values are `string' and `integer'."
      (and (tramp-file-name-p vec)
           (with-tramp-connection-property vec
               (format "groups-%s" id-format)
             (tramp-file-name-handler
              'tramp-get-remote-groups vec id-format))))

    (define tramp-file-mode-type-map
      '((0 . "-") (1 . "p") (2 . "c") (3 . "m") (4 . "d") (5 . "?")
        (6 . "b") (7 . "?") (8 . "-") (9 . "n") (10 . "l") (11 . "?")
        (12 . "s") (13 . "D") (14 . "w")))
    ;; ^ GNU Emacs's `tramp-file-mode-type-map` (`tramp.el:6660').

    (define (tramp-file-mode-permissions perm suid suid-text)
      "Convert a permission bitset into a string.
This is used internally by `tramp-file-mode-from-int'."
      (let ((r (> (logand perm 4) 0))
            (w (> (logand perm 2) 0))
            (x (> (logand perm 1) 0)))
        (concat (if r "r" "-")
                (if w "w" "-")
                (cond ((and suid x) suid-text)
                      (suid (upcase suid-text))
                      (x "x")
                      (else "-")))))

    (define (tramp-file-mode-from-int mode)
      "Turn an integer representing a file MODE into an ls(1)-like string."
      (let ((type (cdr (assoc (logand (ash mode -12) 15)
                              tramp-file-mode-type-map)))
            (user (logand (ash mode -6) 7))
            (group (logand (ash mode -3) 7))
            (other (logand (ash mode 0) 7))
            (suid (> (logand (ash mode -9) 4) 0))
            (sgid (> (logand (ash mode -9) 2) 0))
            (sticky (> (logand (ash mode -9) 1) 0)))
        (set! user (tramp-file-mode-permissions user suid "s"))
        (set! group (tramp-file-mode-permissions group sgid "s"))
        (set! other (tramp-file-mode-permissions other sticky "t"))
        (concat type user group other)))

    (define (tramp-set-file-uid-gid filename . rest)
      "Set the ownership for FILENAME.
If UID and GID are provided, these values are used; otherwise uid
and gid of the corresponding remote or local user is taken,
depending whether FILENAME is remote or local.  Both parameters
must be non-negative integers.
The setgid bit of the upper directory is respected.
If FILENAME is remote, a file name handler is called."
      (let* ((uid (if (pair? rest) (car rest) #f))
             (gid (if (and (pair? rest) (pair? (cdr rest)))
                      (cadr rest)
                      #f)))
        (let ((dir (file-name-directory filename)))
          (if dir
              (let ((modes (file-modes dir)))
                (if (and modes (not (zerop (logand modes #o2000))))
                    (set! gid (file-attribute-group-id
                               (file-attributes dir)))))))
        (if (tramp-tramp-file-p filename)
            (tramp-file-name-handler
             'tramp-set-file-uid-gid filename uid gid)
            ;; On W32 systems, "chown" does not work.
            (if (not (memq system-type '(ms-dos windows-nt)))
                (let ((uid (or (and (natnump uid) uid)
                               (tramp-get-local-uid 'integer)))
                      (gid (or (and (natnump gid) gid)
                               (tramp-get-local-gid 'integer))))
                  (tramp-call-process
                   #f "chown" #f #f #f (format "%d:%d" uid gid)
                   (tramp-unquote-shell-quote-argument filename)))))))

    (define (tramp-get-local-uid id-format)
      "The uid of the local user, in ID-FORMAT.
ID-FORMAT valid values are `string' and `integer'."
      ;; We use key nil for local connection properties.
      (with-tramp-connection-property #f (format "uid-%s" id-format)
        (if (eq? id-format 'integer) (user-uid) (user-login-name))))

    (define (tramp-get-local-gid id-format)
      "The gid of the local user, in ID-FORMAT.
ID-FORMAT valid values are `string' and `integer'."
      ;; We use key nil for local connection properties.
      (with-tramp-connection-property #f (format "gid-%s" id-format)
        (cond
         ((eq? id-format 'integer) (group-gid))
         ((eq? id-format 'string) (group-name (group-gid)))
         (else (file-attribute-group-id
                (file-attributes "~/" id-format))))))

    (define (tramp-get-local-locale . rest)
      "Determine locale, supporting UTF8 if possible.
VEC is used for tracing."
      ;; We use key nil for local connection properties.
      (with-tramp-connection-property #f "locale"
        (let ((vec (if (pair? rest) (car rest) #f))
              (candidates '("en_US.utf8" "C.utf8" "en_US.UTF-8"))
              (locale #f))
          (with-temp-buffer
            (if (not (or (eq? system-type 'windows-nt)
                         (not (zerop (tramp-call-process
                                      #f "locale" #f #t #f "-a")))))
                (while (pair? candidates)
                  (goto-char (point-min))
                  (if (string-match-p
                       (rx bol (literal (car candidates)) (? "\r") eol)
                       (buffer-string))
                      (begin
                        (set! locale (car candidates))
                        (set! candidates '()))
                      (set! candidates (cdr candidates))))))
          ;; Return value.
          (when vec (tramp-message vec 7 "locale %s" (or locale "C")))
          (or locale "C"))))

    (define (tramp-read-id-output vec)
      "Read in connection buffer the output of the `id' command.
Set connection properties \"{uid,gid,groups}-{integer,string}\"."
      (with-current-buffer (tramp-get-connection-buffer vec)
        (let ((uid-integer #f) (uid-string #f)
              (gid-integer #f) (gid-string #f)
              (groups-integer '()) (groups-string '()))
          (goto-char (point-min))
          ;; Read uid.
          (when (search-forward-regexp
                 (rx "uid=" (group (+ digit))
                     "(" (group (+ (any "_-" alnum))) ")")
                 #f 'noerror)
            (set! uid-integer (string-to-number (match-string 1)))
            (set! uid-string (match-string 2)))
          ;; Read gid.
          (when (search-forward-regexp
                 (rx "gid=" (group (+ digit))
                     "(" (group (+ (any "_-" alnum))) ")")
                 #f 'noerror)
            (set! gid-integer (string-to-number (match-string 1)))
            (set! gid-string (match-string 2)))
          ;; Read groups.
          (when (search-forward-regexp (rx "groups=") #f 'noerror)
            (while (looking-at
                    (rx (group (+ digit))
                        "(" (group (+ (any "_-" alnum))) ")"))
              (set! groups-integer
                    (cons (string-to-number (match-string 1))
                          groups-integer))
              (set! groups-string
                    (cons (match-string 2) groups-string))
              (goto-char (match-end 0))
              (skip-chars-forward ",")))
          ;; Set connection properties.
          (tramp-set-connection-property vec "uid-integer" uid-integer)
          (tramp-set-connection-property vec "uid-string" uid-string)
          (tramp-set-connection-property vec "gid-integer" gid-integer)
          (tramp-set-connection-property vec "gid-string" gid-string)
          (tramp-set-connection-property
           vec "groups-integer"
           (and (pair? groups-integer) (nreverse groups-integer)))
          (tramp-set-connection-property
           vec "groups-string"
           (and (pair? groups-string) (nreverse groups-string))))))

    (define (tramp-convert-file-attributes vec localname id-format attr)
      "Convert `file-attributes' ATTR generated Tramp backend functions.
Convert file mode bits to string and set virtual device number.
Set file uid and gid according to ID-FORMAT.  LOCALNAME is used
to cache the result.  Return the modified ATTR."
      (let ((result
             (with-tramp-file-property vec localname "file-attributes"
               (if (not attr)
                   #f
                   (let ((a attr))
                     (save-match-data
                       ;; Remove ANSI control escape sequences from symlink.
                       (when (stringp (car a))
                         (while (string-match ansi-color-control-seq-regexp
                                              (car a))
                           (set-car! a (replace-match "" #f #f (car a)))))
                       ;; Convert uid and gid.  Use
                       ;; `tramp-unknown-id-integer' as indication of
                       ;; unusable value.
                       (when (pair? (nth 2 a))
                         (if (and (number? (cdr (nth 2 a)))
                                  (< (cdr (nth 2 a)) 0))
                             (set-cdr! (car (nthcdr 2 a))
                                       tramp-unknown-id-integer))
                         (if (and (floatp (cdr (nth 2 a)))
                                  (<= (cdr (nth 2 a)) most-positive-fixnum))
                             (set-cdr! (car (nthcdr 2 a))
                                       (inexact->exact
                                        (round (cdr (nth 2 a)))))))
                       (when (pair? (nth 3 a))
                         (if (and (number? (cdr (nth 3 a)))
                                  (< (cdr (nth 3 a)) 0))
                             (set-cdr! (car (nthcdr 3 a))
                                       tramp-unknown-id-integer))
                         (if (and (floatp (cdr (nth 3 a)))
                                  (<= (cdr (nth 3 a)) most-positive-fixnum))
                             (set-cdr! (car (nthcdr 3 a))
                                       (inexact->exact
                                        (round (cdr (nth 3 a)))))))
                       ;; Convert last access time.
                       (if (not (list? (nth 4 a)))
                           (set-car! (nthcdr 4 a)
                                     (seconds-to-time (nth 4 a))))
                       ;; Convert last modification time.
                       (if (not (list? (nth 5 a)))
                           (set-car! (nthcdr 5 a)
                                     (seconds-to-time (nth 5 a))))
                       ;; Convert last status change time.
                       (if (not (list? (nth 6 a)))
                           (set-car! (nthcdr 6 a)
                                     (seconds-to-time (nth 6 a))))
                       ;; Convert file size.
                       (when (< (nth 7 a) 0)
                         (set-car! (nthcdr 7 a) -1))
                       (when (and (floatp (nth 7 a))
                                  (<= (nth 7 a) most-positive-fixnum))
                         (set-car! (nthcdr 7 a)
                                   (inexact->exact (round (nth 7 a)))))
                       ;; Convert file mode bits to string.
                       (if (not (stringp (nth 8 a)))
                           (begin
                             (set-car! (nthcdr 8 a)
                                       (tramp-file-mode-from-int (nth 8 a)))
                             (when (stringp (car a))
                               (string-set! (nth 8 a) 0 #\l))))
                       ;; Convert directory indication bit.
                       (when (string-prefix-p "d" (nth 8 a))
                         (set-car! a #t))
                       ;; Convert symlink from
                       ;; `tramp-do-file-attributes-with-stat' and
                       ;; `tramp-sudoedit-handle-file-attributes'.
                       ;; Decode also multibyte string.
                       (when (pair? (car a))
                         (let* ((s (caar a))
                                (m (and (stringp s)
                                        (string-match
                                         (rx bos (+ nonl) " -> "
                                             (group (+ nonl)) eos)
                                         s))))
                           (set-car! a
                                     (and m
                                          (list->string
                                           (map code-point->char
                                                (u32vector->list
                                                 (decode-coding-string
                                                  (match-string 1 s)
                                                  'utf-8))))))))
                       ;; Quote remote-like symlink.
                       (when (and (stringp (car a))
                                  (tramp-tramp-file-p (car a)))
                         (set-car! a (file-name-quote (car a) 'top)))
                       ;; Set file's gid change bit.
                       (let ((g (tramp-get-remote-gid vec 'integer)))
                         (set-car! (nthcdr 9 a)
                                   (not (= (cdr (nth 3 a))
                                           (or g tramp-unknown-id-integer)))))
                       ;; Convert inode.
                       (when (floatp (nth 10 a))
                         (set-car! (nthcdr 10 a)
                                   (guard (e (else (tramp-get-inode vec)))
                                     (let ((high (nth 10 a))
                                           (middle #f)
                                           (low #f))
                                       (if (<= high most-positive-fixnum)
                                           (inexact->exact (floor high))
                                           (begin
                                             ;; The low 16 bits.
                                             (set! low (mod high #x10000))
                                             (set! high (/ high #x10000))
                                             (if (<= high most-positive-fixnum)
                                                 (cons (inexact->exact (floor high))
                                                       (inexact->exact (floor low)))
                                                 (begin
                                                   ;; The middle 24 bits.
                                                   (set! middle
                                                         (mod high #x1000000))
                                                   (set! high (/ high #x1000000))
                                                   (cons
                                                    (inexact->exact (floor high))
                                                    (cons
                                                     (inexact->exact (floor middle))
                                                     (inexact->exact (floor low))))))))))))
                       ;; Set virtual device number.
                       (set-car! (nthcdr 11 a) (tramp-get-device vec))
                       ;; Set SELinux context.
                       (when (stringp (nth 12 a))
                         (tramp-set-file-property
                          vec localname "file-selinux-context"
                          (string-split (nth 12 a) ":" 'omit)))
                       ;; Remove optional entries.
                       (set-cdr! (nthcdr 11 a) '())
                       a))))))
        ;; Return normalized result.
        (and result
             (append (take 2 result)
                     (if (eq? id-format 'string)
                         (list (car (nth 2 result)) (car (nth 3 result)))
                         (list (cdr (nth 2 result)) (cdr (nth 3 result))))
                     (nthcdr 4 result)))))

    (define (tramp-delete-temp-file-function)
      "Remove temporary files related to current buffer."
      (when (stringp (tramp-temp-buffer-file-name))
        (ignore-errors (delete-file (tramp-temp-buffer-file-name)))))

    (add-hook *kill-buffer-hook* tramp-delete-temp-file-function)
    (add-hook tramp-unload-hook
              (lambda ()
                (remove-hook *kill-buffer-hook*
                             tramp-delete-temp-file-function)))

    (define (tramp-handle-make-auto-save-file-name)
      "Like `make-auto-save-file-name' for Tramp files.
Returns a file name in `tramp-auto-save-directory' for autosaving
this file, if that variable is non-nil."
      ;; `tramp.el:7174'.
      (let ((orig-filename (buffer-file-name)))
        (with-parsed-tramp-file-name orig-filename #f
          (when (stringp (*tramp-auto-save-directory*))
            (*tramp-auto-save-directory*
             (expand-file-name (*tramp-auto-save-directory*))))
          ;; Create directory.
          (unless (or (not (*tramp-auto-save-directory*))
                      (file-exists-p (*tramp-auto-save-directory*)))
            (with-file-modes #o700
              (make-directory (*tramp-auto-save-directory*) #t)))
          (let* ((auto-save-directory (*tramp-auto-save-directory*))
                 (filename orig-filename)
                 (transformed
                  (if (not auto-save-directory)
                      filename
                      (expand-file-name
                       (tramp-subst-strs-in-string
                        '(("_" . "|") ("/" . "_a") (":" . "_b")
                          ("|" . "__") ("[" . "_l") ("]" . "_r"))
                        (file-name-unquote filename))
                       auto-save-directory)))
                 (result
                  (parameterize
                      ((*auto-save-file-name-transforms*
                        (if (not auto-save-directory)
                            (*auto-save-file-name-transforms*)
                            '())))
                    (with-temp-buffer
                      (set!buffer-file-name (current-buffer) transformed)
                      (tramp-run-real-handler
                       'make-auto-save-file-name '())))))
            ;; Protect against security hole.
            (when (and (not (*tramp-allow-unsafe-temporary-files*))
                       (*auto-save-default*)
                       (file-in-directory-p result
                                            (temporary-file-directory))
                       (= (or (file-attribute-user-id
                               (file-attributes filename 'integer))
                              tramp-unknown-id-integer)
                          tramp-root-id-integer)
                       (not (with-tramp-connection-property
                                (tramp-get-process v)
                              "unsafe-temporary-file"
                              (yes-or-no-p
                               (concat
                                "Autosave file on local temporary directory, "
                                "do you want to continue?")))))
              (tramp-error v 'file-error "Unsafe autosave file name"))
            result))))

    (define (tramp-subst-strs-in-string alist string)
      "Replace all occurrences of the string FROM with TO in STRING.
ALIST is of the form ((FROM . TO) ...)."
      (save-match-data
        (while (pair? alist)
          (let* ((pr (car alist))
                 (from (car pr))
                 (to (cdr pr)))
            (while (string-match (rx (literal from)) string)
              (set! string (replace-match to #t #t string)))
            (set! alist (cdr alist))))
        string))

    (define (tramp-handle-temporary-file-directory)
      "Like `temporary-file-directory' for Tramp files."
      (call-with-current-continuation
       (lambda (return)
         (for-each
          (lambda (dir)
            (when (and (stringp dir) (file-directory-p dir)
                       (file-writable-p dir))
              (return (expand-file-name dir))))
          (list
           (ignore-errors
             (tramp-get-remote-tmpdir
              (tramp-dissect-file-name (default-directory))))
           (default-directory)))
         #f)))

    (define (tramp-handle-make-nearby-temp-file prefix . rest)
      "Like `make-nearby-temp-file' for Tramp files."
      (let ((dir-flag (if (pair? rest) (car rest) #f))
            (suffix (if (and (pair? rest) (pair? (cdr rest)))
                        (cadr rest)
                        #f)))
        (parameterize ((*temporary-file-directory*
                        (temporary-file-directory)))
          (make-temp-file prefix dir-flag suffix))))

    (define tramp-initial-end-of-output "#$ ")
    ;; ^ GNU Emacs's `defconst` (`tramp-sh.el:95'): declared here until
    ;;   `tramp-sh.scm` is ported, because `with-tramp-local-environment`
    ;;   below reads it.

    (define-syntax with-tramp-local-environment
      ;; GNU Emacs's `with-tramp-local-environment` (`tramp.el:7259`.
      ;; The connection-local default system variables it let-binds are
      ;; plain globals in this tree and cannot be dynamically rebound;
      ;; the defaults are their values here anyway (see DEPARTURES).
      (syntax-rules ()
        ((_ body ...)
         (call-with-buffer-local
          'default-directory tramp-compat-temporary-file-directory
          (lambda ()
            (parameterize ((*temporary-file-directory*
                            tramp-compat-temporary-file-directory)
                           (*process-environment*
                            (list-copy (*process-environment*))))
              (setenv "TERM" (*tramp-terminal-type*))
              (setenv "PROMPT_COMMAND" #f)
              (setenv "PS1" tramp-initial-end-of-output)
              (setenv "INSIDE_EMACS" (tramp-inside-emacs))
              body ...))))))

    (define (tramp-start-process vec name buffer program . args)
      "Call `start-process' on the local host.
Run post process creation actions.  Traces are written with verbosity of 6."
      (let* ((vec (or vec (let ((c (*tramp-current-connection*)))
                            (and (pair? c) (car c)))))
             (p (with-tramp-local-environment
                  (apply start-process name buffer program args))))
        ;; Initialize variables.
        (tramp-post-process-creation p vec)
        p))

    (define (tramp-call-process vec program . rest)
      "Call `call-process' on the local host.
It always returns a return code.  The Lisp error raised when
PROGRAM is nil is trapped also, returning 1.  Furthermore, traces
are written with verbosity of 6."
      (let* ((infile (if (pair? rest) (car rest) #f))
             (destination (if (and (pair? rest) (pair? (cdr rest)))
                              (cadr rest)
                              #f))
             (display (if (and (pair? rest) (pair? (cdr rest))
                               (pair? (cddr rest)))
                          (caddr rest)
                          #f))
             (args (if (and (pair? rest) (pair? (cdr rest))
                            (pair? (cddr rest)))
                       (cdddr rest)
                       '()))
             (destination (if (eq? destination #t)
                              (current-buffer)
                              destination))
             (vec (or vec (let ((c (*tramp-current-connection*)))
                            (and (pair? c) (car c)))))
             (output #f)
             (error #f)
             (result #f))
        (tramp-message
         vec 6 "`%s %s' %s %s"
         program (string-join args " ") infile destination)
        (condition-case err
            (with-temp-buffer
              (set! result
                    (with-tramp-local-environment
                      (apply call-process program infile
                             (if destination destination #t)
                             display args)))
              (set! output (tramp-get-buffer-string destination))
              ;; `result' could also be an error string.
              (when (stringp result)
                (set! error result)
                (set! result 1)))
          (error
           (set! error (error-message-string err))
           (set! result 1)))
        (if (tramp-string-empty-or-nil-p error)
            (tramp-message vec 6 "%s\n%s" result output)
            (tramp-message vec 6 "%s\n%s\n%s" result output error))
        result))

    (define (tramp-call-process-region vec start end program . rest)
      "Call `call-process-region' on the local host.
It always returns a return code.  The Lisp error raised when
PROGRAM is nil is trapped also, returning 1.  Furthermore, traces
are written with verbosity of 6."
      (let* ((delete (if (pair? rest) (car rest) #f))
             (buffer (if (and (pair? rest) (pair? (cdr rest)))
                         (cadr rest)
                         #f))
             (buffer (if (eq? buffer #t) (current-buffer) buffer))
             (display (if (and (pair? rest) (pair? (cdr rest))
                               (pair? (cddr rest)))
                          (caddr rest)
                          #f))
             (args (if (and (pair? rest) (pair? (cdr rest))
                            (pair? (cddr rest)))
                       (cdddr rest)
                       '()))
             (vec (or vec (let ((c (*tramp-current-connection*)))
                            (and (pair? c) (car c)))))
             (result #f))
        (tramp-message
         vec 6 "`%s %s' %s %s %s %s"
         program (string-join args " ") start end delete buffer)
        (condition-case err
            (begin
              (set! result
                    (with-tramp-local-environment
                      (apply call-process-region
                             start end program delete buffer display args)))
              ;; `result' could also be an error string.
              (when (stringp result)
                (signal 'file-error (list result)))
              (if (zerop result)
                  (tramp-message vec 6 "%d" result)
                  (tramp-message
                   vec 6 "%d\n%s" result (tramp-get-buffer-string buffer))))
          (error
           (set! result 1)
           (tramp-message vec 6 "%d\n%s" result (error-message-string err))))
        result))

    (define (tramp-process-lines vec program . args)
      "Call `process-lines' on the local host.
If an error occurs, it returns nil.  Traces are written with
verbosity of 6."
      (let ((vec (or vec (let ((c (*tramp-current-connection*)))
                           (and (pair? c) (car c)))))
            (result #f))
        (if (pair? args)
            (tramp-message vec 6 "%s %s" program (string-join args " "))
            (tramp-message vec 6 "%s" program))
        (set! result
              (condition-case err
                  (with-tramp-local-environment
                    (apply process-lines program args))
                (error
                 (tramp-error vec (car err) (cdr err)))))
        (tramp-message vec 6 "\n%s" (string-join result "\n"))
        result))

    (define (tramp-process-running-p process-name)
      "Return t if system process PROCESS-NAME is running for `user-login-name'."
      (when (stringp process-name)
        (let ((dir (temporary-file-directory)))
          (call-with-buffer-local
           'default-directory dir
           (lambda ()
             (call-with-current-continuation
              (lambda (return)
                (for-each
                 (lambda (pid)
                   (let* ((attributes (process-attributes pid))
                          (comm-cell (and (pair? attributes)
                                          (assq 'comm attributes)))
                          (user-cell (and (pair? attributes)
                                          (assq 'user attributes)))
                          (comm (and comm-cell (cdr comm-cell)))
                          (user (and user-cell (cdr user-cell))))
                     (when (and (pair? attributes)
                                (string? comm)
                                (string? user)
                                (string-equal user (user-login-name))
                                (eq? #t (compare-strings
                                         comm 0 15 process-name 0 15)))
                       (return #t))))
                 (list-system-processes))
                #f)))))))

    (define (tramp-get-remote-null-device vec)
      "Return null device on the remote host identified by VEC.
If VEC is `tramp-null-hop', return local null device."
      (if (equal? vec tramp-null-hop)
          null-device
          (with-tramp-connection-property vec "null-device"
            (call-with-buffer-local
             'default-directory (tramp-make-tramp-file-name vec)
             (lambda () null-device)))))

    (define (tramp-interrupt-process . args)
      "Interrupt remote PROCESS.
PROCESS can be a process, a buffer with an associated process, the
name of a process or buffer, or nil to default to the current buffer."
      ;; `tramp.el:7526'.  CURRENT-GROUP is not implemented yet.
      (let* ((process (if (pair? args) (car args) #f))
             (_current-group (if (and (pair? args) (pair? (cdr args)))
                                 (cadr args) #f))
             (proc (cond
                    ((processp process) process)
                    ((bufferp process) (get-buffer-process process))
                    ((string? process)
                     (or (get-process process)
                         (let ((buf (and (get-buffer process)
                                         (get-buffer process))))
                           (and buf (get-buffer-process buf)))))
                    ((not process) (get-buffer-process (current-buffer)))
                    (else process)))
             (pid (and (processp proc) (process-get proc 'remote-pid))))
        (if (and (processp proc) pid)
            (if (not (process-live-p proc))
                (tramp-error proc 'error "Process ~a is not active" proc)
                (begin
                  (tramp-message proc 5 "Interrupt process ~s with pid ~s"
                                 proc pid)
                  ;; This is for tramp-sh.el.  Other backends do not
                  ;; support this (yet).  Not all "kill" implementations
                  ;; support process groups by negative pid, so we try
                  ;; both variants.
                  ((*tramp-send-command-function*)
                   (process-get proc 'tramp-vector)
                   (format "(\\kill -2 -%d || \\kill -2 %d) 2>%s"
                           pid pid
                           (tramp-get-remote-null-device
                            (process-get proc 'tramp-vector))))
                  ;; Wait, until the process has disappeared.  If it
                  ;; doesn't, fall back to the default implementation.
                  (while (tramp-accept-process-output proc))
                  (not (process-live-p proc))))
            #f)))

    (define (tramp-signal-process process sigcode . rest)
      "Send PROCESS the signal with code SIGCODE."
      ;; `tramp.el:7564'.
      (let ((remote (if (pair? rest) (car rest) #f)))
        (when (string? process)
          (let ((p (get-process process)))
            (set! process
                  (cond
                   (p p)
                   ((string-match-p (rx bol (+ digit) eol) process)
                    (string-to-number process))
                   (else
                    (signal 'wrong-type-argument
                            (list 'processp process)))))))
        (let ((pid #f) (vec #f))
          (cond
           ((processp process)
            (set! pid (process-get process 'remote-pid))
            (set! vec (process-get process 'tramp-vector)))
           ((number? process)
            (set! pid process)
            (set! vec (and (stringp remote)
                           (tramp-dissect-file-name remote))))
           (else
            (signal 'wrong-type-argument (list 'processp process))))
          (cond
           ((symbol? sigcode)
            (let* ((name (string-upcase (symbol->string sigcode)))
                   (s (if (string-prefix-p "SIG" name)
                          (substring name 3)
                          name)))
              (set! sigcode s)))
           ((not (number? sigcode))
            (signal 'wrong-type-argument (list 'numberp sigcode))))
          ;; If it's a Tramp process, send SIGCODE remotely.
          (if (and pid vec)
              (begin
                (tramp-message
                 vec 5 "Send signal ~s to process ~s with pid ~s"
                 sigcode process pid)
                ;; This is for tramp-sh.el.  Other backends do not
                ;; support this (yet).
                (if (tramp-send-command-and-check
                     vec (format "\\kill -%s %d" sigcode pid))
                    0 -1))
              #f))))

    (add-hook 'interrupt-process-functions tramp-interrupt-process)
    (add-hook tramp-unload-hook
              (lambda ()
                (remove-hook 'interrupt-process-functions
                             tramp-interrupt-process)))
    (add-hook 'signal-process-functions tramp-signal-process)
    (add-hook tramp-unload-hook
              (lambda ()
                (remove-hook 'signal-process-functions
                             tramp-signal-process)))

    ;; `tramp.el:2911': register the file name handlers when the library
    ;; has been loaded.  (Emacs's `;;;###autoload' also registers the
    ;; autoload handler at startup; this tree loads the library on demand
    ;; through the file name handler table once it is wired in `main.scm'.)
    (tramp--with-startup tramp-register-file-name-handlers)

    ;; The startup hooks run at the very end of the library, as
    ;; `tramp--startup-hook` does in Emacs.
    (for-each (lambda (hook) (hook))
              (reverse tramp--with-startup-hooks))
    (set! tramp--startup-done #t)))
