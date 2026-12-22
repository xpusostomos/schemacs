(define-library (schemacs net tramp-sh)
  ;; GNU Emacs's `lisp/net/tramp-sh.el'.  Ported so far: the options and
  ;; variables, the method table, the completion-function tables, the
  ;; optional method enablers, the remote-shell extra arguments and the
  ;; two action tables; the 28 remote script constants and the handler
  ;; alist; the shell option/quoting helpers and the inline coding tables;
  ;; the send-command stack; and the connection machinery (script
  ;; expansion, remote executable/command getters, shell opening, the
  ;; interactive shell setup, inline encoding/compression discovery and
  ;; `tramp-maybe-open-connection').
  ;;
  ;; Named departures and gaps:
  ;;   * Every `defcustom' is a starred `define-custom` parameter, read
  ;;     by calling it (`(*tramp-use-connection-share*)').  Plain
  ;;     `defvar's keep Emacs's names.
  ;;   * `tramp-histfile-override' and `tramp-initial-end-of-output' are
  ;;     defined in `tramp.scm' (a placement departure from Emacs, which
  ;;     has them here) because `tramp.el' itself reads them; this
  ;;     library imports them from there rather than defining a second
  ;;     parameter.
  ;;   * `tramp-methods' is a plain variable in `tramp.scm'; mutation
  ;;     across libraries must go through its `set!tramp-methods' setter.
  ;;     `tramp-default-method-alist' and `tramp-default-user-alist' are
  ;;     parameters and are updated with `add-to-list' as in Emacs.
  ;;   * `tramp--with-startup' runs its thunk immediately when the
  ;;     startup list has already drained (see `tramp.scm'), so the
  ;;     method table here is installed at load time.
  ;;   * The Windows-only arms remain written with `system-type'
  ;;     (always `gnu/linux' here), so the non-Windows path is taken.
  ;;   * The file-name handler alist is carried as data.  The handler
  ;;     chunk is in (make-symbolic-link, file-truename, file-exists-p,
  ;;     file-attributes and its ls/perl/stat parsers,
  ;;     visited-file-modtime, modes/times, ids, SELinux, ACL,
  ;;     permissions, directory-files-and-attributes, all-completions,
  ;;     add-name-to-file, make-directory, delete-directory,
  ;;     delete-file, expand-file-name, copy/rename cluster,
  ;;     file-local-copy, process-file, make-process, write-region,
  ;;     exec-path, file-system-info, file-notify, insert-directory and
  ;;     dired-compress-file) and its dispatcher
  ;;     (`tramp-sh-file-name-handler', `tramp-sh-file-name-handler-p',
  ;;     registered in `tramp--backend-file-name-handler-alists' and the
  ;;     foreign-handler alist).  The handler symbols in the alist are
  ;;     resolved through this library or `(schemacs net tramp)' because
  ;;     there is no function obarray; `tramp-sh-handle-dired-compress-file'
  ;;     is the Emacs 31.1 compatibility wrapper (that Emacs does not have
  ;;     the operation).
  ;;     `tramp-sh-handle-vc-registered', its `tramp-vc-file-name-handler'
  ;;     and `*tramp-vc-registered-file-names*' are carried.  Not ported
  ;;     from `tramp-sh.el': `tramp-handle-load' (load is not ported).
  ;;     `tramp-sh--read-from-buffer' translates the scripts' Elisp
  ;;     `nil`/`t` tokens to `#f`/`#t` recursively.
  ;;   * `tramp-bundle-read-file-names' is both a script constant and a
  ;;     function in Emacs (Lisp-2); the function is
  ;;     `%tramp-bundle-read-file-names' here.
  ;;   * Script constants held as symbols in Emacs and read with
  ;;     `symbol-value' are resolved through `%tramp-sh-script-alist';
  ;;     local coding function symbols through
  ;;     `%tramp-sh-local-coding-procedure' (`uudecode-decode-region' is
  ;;     not ported and signals by name).
  ;;   * `tramp-get-inline-coding' returns Scheme procedures where Emacs
  ;;     returns lambda forms, and procedures for local coding functions
  ;;     where Emacs returns a function symbol.  `tramp-cleanup-connection'
  ;;     and `tramp-list-remote-buffers' remain the seams tramp.scm
  ;;     declared until tramp-cmds is ported.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (schemacs custom) define-custom)
    (only (schemacs core byte-run) define-obsolete-variable-alias)
    (only (schemacs core rx) rx)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs fns) md5 concat mapconcat %assoc %assq %substring
          string-equal length< string-search symbol-name nth copy-sequence
          mapcar substring-no-properties identity delete length>)
    (only (guile) caddr cdddr cadddr cddddr caadr catch throw delq
          current-module resolve-module module-ref logand logior random)
    (only (schemacs core gv) setf)
    (only (schemacs core subr-x) string-join when-let* if-let* and-let*
          string-remove-prefix thread-last)
    (only (schemacs shell) *shell-prompt-pattern*)
    (only (schemacs core seq) seq-remove seq-uniq seq-some seq-difference)
    (only (schemacs core timer) run-at-time with-timeout)
    (only (schemacs format-spec) format-spec format-spec-make)
    (only (schemacs casefiddle) upcase downcase capitalize)
    (only (schemacs subr) add-to-list with-temp-buffer search-forward-regexp
          search-backward-regexp ignore-errors zerop string-prefix-p
          string-suffix-p string-trim string-replace split-string string-split
          copy-tree flatten-tree version< signal condition-case
          shell-quote-argument ignore run-hooks intern intern-soft)
    (only (schemacs editfns) format format-message user-login-name user-uid
          *inhibit-message* with-temp-message
          buffer-string goto-char point-min point-max point line-end-position
          line-beginning-position forward-line delete-region
          buffer-substring buffer-substring-no-properties char-equal char-after
          save-excursion eobp base64-encode-region base64-decode-region
          buffer-size insert-buffer-substring insert bolp
          narrow-to-region widen save-restriction)
    (only (schemacs search) string-match-p string-match match-string
          match-beginning match-end looking-at-p looking-at replace-match
          search-forward search-backward save-match-data)
    (only (schemacs syntax) skip-chars-forward)
    (only (schemacs lread) read-from-string)
    (only (schemacs buffer) *case-fold-search* *inhibit-read-only*
          with-current-buffer buffer-live-p buffer-local-value bufferp
          buffer-modified-p set-buffer-modified-p set!buffer-read-only
          buffer-file-name current-buffer buffer-name generate-new-buffer
          erase-buffer call-with-buffer-local default-directory)
    (only (schemacs process) processp process-buffer delete-process
          process-live-p process-get process-put set-process-sentinel
          set-process-filter set-process-buffer set-process-query-on-exit-flag
          process-sentinel process-mark get-buffer-process
          accept-process-output make-process start-file-process
          process-coding-system set-process-coding-system
          *process-connection-type*)
    (only (schemacs coding) coding-system-list
          coding-system-change-eol-conversion coding-system-base
          detect-coding-region decode-coding-region
          *coding-system-for-read* *coding-system-for-write*
          *last-coding-system-used* *file-coding-system-alist*)
    (only (schemacs simple) string-empty-p *non-essential*
          delete-blank-lines shell-command-to-string insert-newline
          *process-file-return-signal-string*)
    (only (schemacs startup) system-type)
    (only (schemacs data) natnump numberp symbolp listp functionp fboundp
          number-to-string string-to-number)
    (only (schemacs env) *process-environment* getenv getenv-internal
          setenv setenv-internal)
    (only (schemacs fileio) directory-file-name file-name-directory
          file-name-nondirectory file-name-as-directory file-exists-p
          file-writable-p file-readable-p file-symlink-p file-regular-p
          file-directory-p directory-name-p file-modes set-file-modes
          set-file-times copy-file rename-file make-symbolic-link
          access-file visited-file-modtime *inhibit-file-name-handlers*
          *inhibit-file-name-operation* *file-name-handler-alist*)
    (only (schemacs dired-aux) dired-compress-file)
    (only (schemacs files) expand-file-name executable-find
          *small-temporary-file-directory* *remote-file-name-inhibit-cache*
          null-device delete-file delete-directory make-directory file-truename
          *temporary-file-directory* *file-precious-flag*
          directory-files-no-dot-files-regexp default-file-modes
          file-name-unquote file-extended-attributes
          set-file-extended-attributes copy-directory
          copy-directory-create-symlink abort-if-file-too-large
          with-temp-file insert-file-contents-literally write-region
          clear-visited-file-modtime kill-buffer
          *ls-lisp-use-insert-directory-program* file-relative-name
          *revert-buffer-in-progress*)
    (only (schemacs filelock) create-lockfiles)
    (only (schemacs keymap) lookup-key *special-event-map*)
    (only (schemacs filenotify) file-notify-callback)
    (only (schemacs textprop) get-text-property put-text-property
          next-single-property-change)
    (only (schemacs marker) set-marker copy-marker)
    (only (schemacs core nadvice) add-function)
    (only (schemacs xdisp) file-remote-p redisplay)
    (only (schemacs window) get-buffer-window)
    (only (schemacs minibuffer) yes-or-no-p)
    (only (schemacs autorevert) auto-revert-active-p)
    (only (schemacs diredc) file-attributes file-attribute-type
          file-attribute-size file-attribute-modification-time
          file-attribute-user-id file-attribute-group-id)
    (only (schemacs print) prin1-to-string)
    (only (schemacs timefns) current-time-string current-time
          format-time-string time-less-p time-equal-p float-time)
    (only (schemacs calendar time-date) time-since)
    (only (schemacs ansi-color) ansi-color-control-seq-regexp)
    (only (schemacs net trampver) tramp-inside-emacs)
    (only (schemacs net tramp-uu) tramp-uuencode-region)
    (only (schemacs net tramp-message) *tramp-verbose* tramp-error
          tramp-message tramp-warning tramp-user-error
          tramp-error-with-buffer with-tramp-debug-message
          tramp-with-demoted-errors
          set!tramp-debug-message-fnh-function)
    (only (schemacs net tramp-cache)
          with-tramp-connection-property with-tramp-saved-connection-property
          with-tramp-saved-connection-properties with-tramp-file-property
          tramp-get-connection-property tramp-set-connection-property
          tramp-connection-property-p tramp-flush-connection-property
          tramp-get-file-property tramp-set-file-property
          tramp-file-property-p tramp-flush-file-property
          tramp-flush-file-properties
          tramp-suppress-remote-file-name-inhibit-cache
          tramp-cache-undefined)
    (only (schemacs net tramp-compat)
          tramp-compat-temporary-file-directory
          tramp-compat-make-temp-name tramp-compat-make-temp-file
          tramp-compat-funcall)
    (only (schemacs net tramp)
          tramp-methods set!tramp-methods
          with-parsed-tramp-file-name
          tramp-handle-file-truename tramp-handle-file-readable-p
          tramp-handle-insert-directory tramp-register-operation-function!
          tramp-convert-file-attributes tramp-time-dont-know
          tramp-time-doesnt-exist tramp-defined-time tramp-time-diff
          tramp-unknown-id-integer tramp-local-host-p tramp-run-real-handler
          tramp-read-id-output tramp-drop-volume-letter
          tramp-equal-remote tramp-tramp-file-p
          tramp-get-remote-uid tramp-get-remote-gid
          tramp-check-cached-permissions tramp-set-file-uid-gid
          tramp-skeleton-make-symbolic-link tramp-skeleton-file-truename
          tramp-skeleton-file-exists-p
          tramp-skeleton-set-file-modes-times-uid-gid
          tramp-skeleton-directory-files-and-attributes
          tramp-skeleton-file-name-all-completions
          tramp-skeleton-make-directory tramp-skeleton-delete-directory
          tramp-skeleton-delete-file tramp-skeleton-expand-file-name
          tramp-get-home-directory tramp-barf-if-file-missing
          tramp-taint-remote-process-buffer tramp-temp-buffer-name
          tramp-get-unique-process-name tramp-skeleton-make-process
          tramp-unquote-file-local-name
          tramp-direct-async-process-p tramp-handle-make-process
          tramp-accept-process-output tramp-post-process-creation tramp-file-notify-process-sentinel
          tramp-gio-events
          tramp-skeleton-copy-directory tramp-skeleton-file-local-copy
          tramp-skeleton-write-region
          tramp-find-file-name-coding-system-alist
          tramp-temp-buffer-file-name set!tramp-temp-buffer-file-name
          tramp-default-file-modes
          tramp-get-local-uid tramp-get-local-gid
          *tramp-local-end-of-line* *tramp-rsh-end-of-line*
          *tramp-password-prompt-not-unique*
          *tramp-operation-not-permitted-regexp*
          *tramp-cleanup-connection-function*
          tramp-local-environment-variable-p
          *tramp-propagate-emacsclient-tramp*
          tramp-skeleton-process-file
          *tramp-get-remote-path-function* *tramp-get-remote-pipe-buf-function*
          *tramp-ssh-or-plink-options-function*
          *tramp-send-command-function*
          *tramp-send-command-and-check-function*
          *tramp-default-method-alist* *tramp-default-user-alist*
          *tramp-local-host-regexp* tramp-root-id-string
          *tramp-terminal-type* *tramp-shell-prompt-pattern*
          tramp-initial-end-of-output *tramp-histfile-override*
          *tramp-encoding-shell* *tramp-encoding-command-switch*
          *tramp-encoding-command-interactive*
          *tramp-chunksize* *tramp-process-connection-type*
          *tramp-connection-timeout* *tramp-connection-min-time-diff*
          *tramp-remote-path* *tramp-remote-process-environment*
          *tramp-restricted-shell-hosts-alist* tramp-system-name
          tramp-stat-marker tramp-stat-quoted-marker
          tramp-set-completion-function
          tramp--with-startup
          tramp-expand-args tramp-get-method-parameter
          tramp-file-name-method tramp-file-name-user
          tramp-file-name-domain tramp-file-name-host tramp-file-name-port
          tramp-file-name-localname tramp-file-name-host-port
          tramp-make-tramp-file-name
          tramp-file-name-unquote-localname tramp-ipv6-regexp
          tramp-unquote-shell-quote-argument tramp-shell-quote-argument
          tramp-null-hop tramp-file-name-p copy-tramp-file-name
          make-tramp-file-name tramp-file-name-equal-p
          tramp-current-connection set!tramp-current-connection
          tramp-multi-hop-p tramp-compute-multi-hops
          tramp-ensure-dissected-file-name tramp-dissect-file-name
          tramp-string-empty-or-nil-p
          with-tramp-progress-reporter
          tramp-call-process tramp-send-string tramp-search-regexp
          tramp-wait-for-regexp tramp-echo-mark tramp-echo-mark-marker
          tramp-echo-mark-marker-length tramp-echoed-echo-mark-regexp
          tramp-get-connection-process tramp-get-process tramp-get-buffer
          tramp-get-connection-name tramp-get-connection-buffer
          tramp-get-buffer-string
          tramp-set-connection-local-variables
          tramp-connectable-p tramp-process-actions tramp-process-sentinel
          tramp-check-for-regexp tramp-start-process tramp-get-local-locale
          *tramp-cleanup-connection-function*
          *tramp-list-remote-buffers-function*
          tramp-get-remote-tmpdir tramp-make-tramp-temp-name
          tramp-make-tramp-temp-file tramp-file-local-name
          tramp-call-process-region tramp-get-remote-null-device
          tramp-replace-environment-variables tramp-file-name-for-operation
          *tramp-sh-file-name-handler-p-function*
          tramp-find-foreign-file-name-handler
          tramp-register-foreign-file-name-handler
          tramp-register-backend-file-name-handler-alist!
          tramp-file-name-regexp
          tramp-file-name-handler tramp-completion-file-name-handler
          tramp-autoload-file-name-handler)
    (only (schemacs vc vc) vc-registered *vc-handled-backends*)
    (only (schemacs vc vc-git) *vc-git-program*)
    (only (schemacs vc vc-hg) *vc-hg-program*))

  (export
    tramp-default-remote-shell
    *tramp-inline-compress-start-size* *tramp-copy-size-limit*
    tramp-end-of-output tramp-end-of-heredoc
    *tramp-use-connection-share*
    tramp-ssh-controlmaster-options
    tramp-ssh-setenv-term-value
    tramp-scp-strict-file-name-checking-value
    tramp-scp-force-scp-protocol-value
    *tramp-use-scp-direct-remote-copying*
    tramp-default-copy-file-name
    tramp-completion-function-alist-rsh
    tramp-completion-function-alist-ssh
    tramp-completion-function-alist-telnet
    tramp-completion-function-alist-su
    tramp-completion-function-alist-sg
    tramp-completion-function-alist-putty
    tramp-enable-nc-method tramp-enable-surs-method
    tramp-enable-sudors-method tramp-enable-run0-method
    tramp-enable-ksu-method tramp-enable-krlogin-method
    tramp-enable-fcp-method
    *tramp-sh-extra-args* *tramp-pipe-stty-settings*
    tramp-actions-before-shell tramp-actions-copy-out-of-band
    tramp-uudecode tramp-readlink-file-truename
    tramp-perl-file-truename tramp-perl-file-name-all-completions
    tramp-shell-print-quoted-string
    tramp-shell-file-name-all-completions
    tramp-perl-file-attributes tramp-stat-file-attributes
    tramp-stat-file-attributes-with-selinux
    tramp-ls-file-attributes
    tramp-perl-directory-files-and-attributes
    tramp-stat-directory-files-and-attributes
    tramp-stat-directory-files-and-attributes-with-selinux
    tramp-perl-id tramp-python-id
    tramp-perl-encode-with-module tramp-perl-decode-with-module
    tramp-perl-encode tramp-perl-decode
    tramp-perl-pack tramp-perl-unpack
    tramp-hexdump-encode tramp-awk-encode
    tramp-hexdump-awk-encode
    tramp-od-encode tramp-od-awk-encode tramp-awk-decode
    tramp-bundle-read-file-names
    tramp-sh-file-name-handler-alist
    tramp-get-sh-extra-args
    tramp-ssh-option-exists-p tramp-plink-option-exists-p
    tramp-ssh-or-plink-options tramp-ssh-setenv-term
    tramp-scp-strict-file-name-checking tramp-scp-force-scp-protocol
    tramp-shell-case-fold tramp-make-copy-file-name
    tramp-check-remote-uname
    tramp-local-coding-commands tramp-remote-coding-commands
    tramp-inline-compress-commands
    tramp-sunos-unames tramp-bsd-unames
    tramp-expand-script tramp-maybe-send-script tramp-run-test
    tramp-find-executable tramp-set-remote-path
    tramp-find-file-exists-command
    tramp-open-shell tramp-find-shell tramp-barf-if-no-shell-prompt
    tramp-config-check tramp-open-connection-setup-interactive-shell
    tramp-find-inline-encoding tramp-call-local-coding-command
    tramp-find-inline-compress tramp-scp-direct-remote-copying
    tramp-timeout-session tramp-maybe-open-connection
    tramp-send-command tramp-wait-for-output tramp-send-command-and-check
    tramp-barf-unless-okay tramp-send-command-and-read
    tramp-method-out-of-band-p
    tramp-get-remote-path tramp-get-remote-arg-max
    tramp-get-remote-pipe-buf tramp-get-remote-locale
    tramp-get-ls-command tramp-get-ls-command-with
    tramp-get-test-command tramp-get-test-nt-command
    tramp-get-file-exists-command tramp-get-remote-ln
    tramp-get-remote-perl tramp-get-remote-stat
    tramp-get-remote-readlink tramp-get-remote-touch
    tramp-get-remote-df tramp-get-remote-gio-monitor
    tramp-get-remote-inotifywait tramp-remote-inotifywait-with-P
    tramp-get-remote-id tramp-get-remote-python
    tramp-get-remote-busybox tramp-get-remote-awk
    tramp-get-remote-hexdump tramp-get-remote-od
    tramp-get-remote-chmod-h tramp-get-remote-mknod-or-mkfifo
    tramp-get-remote-dev-tty tramp-get-inline-compress
    tramp-get-inline-coding
    tramp-sh-handle-make-symbolic-link tramp-sh-handle-file-truename
    tramp-sh-handle-file-exists-p tramp-sh-handle-file-attributes
    tramp-sh-handle-set-visited-file-modtime
    tramp-sh-handle-verify-visited-file-modtime
    tramp-sh-handle-set-file-modes tramp-sh-handle-set-file-times
    tramp-sh-handle-get-home-directory tramp-sh-handle-get-remote-uid
    tramp-sh-handle-get-remote-gid tramp-sh-handle-get-remote-groups
    tramp-sh-handle-set-file-uid-gid tramp-remote-selinux-p
    tramp-sh-handle-file-selinux-context
    tramp-sh-handle-set-file-selinux-context tramp-remote-acl-p
    tramp-sh-handle-file-acl tramp-sh-handle-set-file-acl
    tramp-sh-handle-file-executable-p tramp-sh-handle-file-readable-p
    tramp-sh-handle-file-directory-p tramp-sh-handle-file-writable-p
    tramp-sh-handle-file-ownership-preserved-p
    tramp-sh-handle-directory-files-and-attributes
    tramp-sh-handle-file-name-all-completions
    tramp-sh-handle-add-name-to-file
    tramp-sh-handle-make-directory tramp-sh-handle-delete-directory
    tramp-sh-handle-delete-file tramp-sh-handle-dired-compress-file
    tramp-sh-handle-insert-directory tramp-sh-handle-expand-file-name
    tramp-sh-handle-copy-file tramp-sh-handle-copy-directory
    tramp-sh-handle-rename-file tramp-do-copy-or-rename-file
    tramp-do-copy-or-rename-file-via-buffer
    tramp-do-copy-or-rename-file-directly
    tramp-do-copy-or-rename-file-out-of-band
    tramp-sh-handle-exec-path tramp-sh-handle-file-local-copy
    tramp-sh-handle-file-system-info
    tramp-sh-get-signal-strings tramp-sh-handle-process-file
    tramp-sh-handle-write-region tramp-sh-handle-make-process
    tramp-sh-handle-vc-registered
    tramp-vc-file-name-handler *tramp-vc-registered-file-names*
    tramp-sh-handle-file-notify-add-watch
    tramp-sh-gio-monitor-process-filter
    tramp-sh-inotifywait-process-filter
    tramp-sh-file-name-handler tramp-sh-file-name-handler-p
    ;; Defined in tramp.scm (placement departure); re-exported so a
    ;; `tramp-sh' importer sees Emacs's names.
    tramp-initial-end-of-output *tramp-histfile-override*)

  (begin
    ;; Emacs's bare `(defvar vc-bzr-program vc-git-program vc-hg-program)'
    ;; declarations are omitted here: those options are `defcustom`s of
    ;; the VC backends (`*vc-git-program*` / `*vc-hg-program*` in this
    ;; tree; vc-bzr is not ported), not variables this library defines.

    (define tramp-default-remote-shell "/bin/sh"
      ;; ^ GNU Emacs's `tramp-default-remote-shell' (`tramp-sh.el:42').
      )

    (define-custom *tramp-inline-compress-start-size* 4096
      "The minimum size of compressing where inline transfer.
When inline transfer, compress transferred data of file whose
size is this value or above (up to `tramp-copy-size-limit' for
out-of-band methods).
If it is nil, no compression at all will be applied."
      :group 'tramp
      :type '(choice (const nil) integer)
      :link '(info-link :tag "Tramp manual" "(tramp) Inline methods"))

    (define-custom *tramp-copy-size-limit* 10240
      "Maximum file size where inline copying is preferred to an out-of-the-band copy.
If it is nil, out-of-the-band copy will be used without a check."
      :group 'tramp
      :type '(choice (const nil) integer)
      :link '(info-link :tag "Tramp manual" "(tramp) External methods"))

    ;; `tramp-histfile-override' lives in tramp.scm as
    ;; `*tramp-histfile-override*' (placement departure; see the header).

    (define tramp-end-of-output
      (format "///%s#$"
              (md5 (concat (prin1-to-string (*process-environment*))
                           (current-time-string))))
      ;; ^ GNU Emacs's `tramp-end-of-output' (`tramp-sh.el:87').
      )

    ;; `tramp-initial-end-of-output' lives in tramp.scm (placement
    ;; departure; see the header).

    (define tramp-end-of-heredoc (md5 tramp-end-of-output)
      ;; ^ GNU Emacs's `tramp-end-of-heredoc' (`tramp-sh.el:96').
      )

    (define-custom *tramp-use-connection-share*
      (not (eq? system-type 'windows-nt))
      "Whether to use connection share in ssh or PuTTY.
Set it to t, if you want Tramp to apply respective options.  These
are `tramp-ssh-controlmaster-options' for ssh, and \"-share\" for PuTTY.
Set it to nil, if you use Control* or Proxy* options in your ssh
configuration.
Set it to `suppress' if you want to disable settings in your
\"~/.ssh/config\" file or in your PuTTY session."
      :group 'tramp
      :version "30.1"
      :type '(choice (const :tag "Set ControlMaster" t)
                     (const :tag "Don't set ControlMaster" nil)
                     (const :tag "Suppress ControlMaster" suppress))
      :safe (lambda (val) (and (memq val '(t nil suppress)) #t))
      :link '(info-link :tag "Tramp manual" "(tramp) Using ssh connection sharing"))

    ;; Emacs declares this alias before the target; here it must follow
    ;; the parameter it shares (the `define-obsolete-variable-alias`
    ;; placement rule).
    (define-obsolete-variable-alias
      tramp-use-ssh-controlmaster-options
      *tramp-use-connection-share* "30.1")

    (define tramp-ssh-controlmaster-options #f
      )

    (define tramp-ssh-setenv-term-value #f
      )

    (define tramp-scp-strict-file-name-checking-value #f
      )

    (define tramp-scp-force-scp-protocol-value #f
      )

    (define-custom *tramp-use-scp-direct-remote-copying* #f
      "Whether to use direct copying between two remote hosts."
      :group 'tramp
      :version "29.1"
      :type 'boolean
      :link '(tramp-info-link :tag "Tramp manual"
                              tramp-use-scp-direct-remote-copying))

    ;;------------------------------------------------------------------
    ;; Initialize `tramp-methods' with the supported methods.
    ;;------------------------------------------------------------------

    (define (tramp--add-method method)
      ;; GNU Emacs's `(add-to-list 'tramp-methods ENTRY)' (`tramp-sh.el:170').
      ;; `tramp-methods' is a plain variable in tramp.scm; the setter is
      ;; the cross-library write.
      (unless (member method tramp-methods)
        (set!tramp-methods (cons method tramp-methods))))

    (tramp--with-startup
     (lambda ()
       (tramp--add-method
        `("rcp"
          (tramp-login-program        "rsh")
          (tramp-login-args           (("%h") ("-l" "%u")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-copy-program         "rcp")
          (tramp-copy-args            (("-p" "%k") ("-r")))
          (tramp-copy-keep-date       #t)
          (tramp-copy-recursive       #t)))
       (tramp--add-method
        `("remcp"
          (tramp-login-program        "remsh")
          (tramp-login-args           (("%h") ("-l" "%u")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-copy-program         "rcp")
          (tramp-copy-args            (("-p" "%k")))
          (tramp-copy-keep-date       #t)))
       (tramp--add-method
        `("scp"
          (tramp-login-program        "ssh")
          (tramp-login-args           (("-l" "%u") ("-p" "%p") ("%c")
                                       ("%w") ("-e" "none") ("%h")))
          (tramp-async-args           (("-q")))
          (tramp-direct-async         ("-t" "-t"))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-copy-program         "scp")
          (tramp-copy-args            (("-P" "%p") ("-p" "%k")
                                       ("%x") ("%y") ("%z")
                                       ("-q") ("-r") ("%c")))
          (tramp-copy-keep-date       #t)
          (tramp-copy-recursive       #t)))
       (tramp--add-method
        `("scpx"
          (tramp-login-program        "ssh")
          (tramp-login-args           (("-l" "%u") ("-p" "%p") ("%c")
                                       ("%w") ("-e" "none") ("-t" "-t")
                                       ("-o" "RemoteCommand=\"%l\"") ("%h")))
          (tramp-async-args           (("-q")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-copy-program         "scp")
          (tramp-copy-args            (("-P" "%p") ("-p" "%k")
                                       ("%x") ("%y") ("%z")
                                       ("-q") ("-r") ("%c")))
          (tramp-copy-keep-date       #t)
          (tramp-copy-recursive       #t)))
       (tramp--add-method
        `("rsync"
          (tramp-login-program        "ssh")
          (tramp-login-args           (("-l" "%u") ("-p" "%p") ("%c")
                                       ("%w") ("-e" "none") ("%h")))
          (tramp-async-args           (("-q")))
          (tramp-direct-async         ("-t" "-t"))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-copy-program         "rsync")
          (tramp-copy-args            (("-t" "%k") ("-p") ("-r") ("-s")
                                       ("-c")))
          (tramp-copy-env             (("RSYNC_RSH") ("ssh") ("%c")))
          (tramp-copy-keep-date       #t)
          (tramp-copy-keep-tmpfile    #t)
          (tramp-copy-recursive       #t)))
       (tramp--add-method
        `("rsh"
          (tramp-login-program        "rsh")
          (tramp-login-args           (("%h") ("-l" "%u")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))))
       (tramp--add-method
        `("remsh"
          (tramp-login-program        "remsh")
          (tramp-login-args           (("%h") ("-l" "%u")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))))
       (tramp--add-method
        `("ssh"
          (tramp-login-program        "ssh")
          (tramp-login-args           (("-l" "%u") ("-p" "%p") ("%c")
                                       ("%w") ("-e" "none") ("%h")))
          (tramp-async-args           (("-q")))
          (tramp-direct-async         ("-t" "-t"))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))))
       (tramp--add-method
        `("sshx"
          (tramp-login-program        "ssh")
          (tramp-login-args           (("-l" "%u") ("-p" "%p") ("%c")
                                       ("%w") ("-e" "none") ("-t" "-t")
                                       ("-o" "RemoteCommand=\"%l\"")
                                       ("%h")))
          (tramp-async-args           (("-q")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))))
       (tramp--add-method
        `("telnet"
          (tramp-login-program        "telnet")
          (tramp-login-args           (("%h") ("%p") ("%n")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))))
       (tramp--add-method
        `("su"
          (tramp-login-program        "su")
          (tramp-login-args           (("-") ("%u")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-connection-timeout   10)))
       (tramp--add-method
        `("sg"
          (tramp-login-program        "sg")
          (tramp-login-args           (("-") ("%u")))
          (tramp-direct-async         ("-c"))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-args    ("-c"))
          (tramp-connection-timeout   10)))
       (tramp--add-method
        `("sudo"
          (tramp-login-program        "env")
          (tramp-login-args           (("SUDO_PROMPT=P\"\"a\"\"s\"\"s\"\"w\"\"o\"\"r\"\"d\"\":")
                                       (,(format "TERM=%s" (*tramp-terminal-type*)))
                                       ("sudo") ("-u" "%u") ("-s") ("-H")
                                       ("%l")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-connection-timeout   10)
          (tramp-session-timeout      300)
          (tramp-password-previous-hop #t)))
       (tramp--add-method
        `("doas"
          (tramp-login-program        "doas")
          (tramp-login-args           (("-u" "%u") ("-s")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-args    ("-c"))
          (tramp-connection-timeout   10)
          (tramp-session-timeout      300)
          (tramp-password-previous-hop #t)))
       (tramp--add-method
        `("plink"
          (tramp-login-program        "plink")
          (tramp-login-args           (("-l" "%u") ("-P" "%p") ("-ssh") ("%c")
                                       ("-t") ("%h") ("\"")
                                       (,(format
                                          "env 'TERM=%s' 'PROMPT_COMMAND=' 'PS1=%s'"
                                          (*tramp-terminal-type*)
                                          tramp-initial-end-of-output))
                                       ("%l") ("\"")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))))
       (tramp--add-method
        `("plinkx"
          (tramp-login-program        "plink")
          (tramp-login-args           (("-load") ("%h") ("%c") ("-t") ("\"")
                                       (,(format
                                          "env 'TERM=%s' 'PROMPT_COMMAND=' 'PS1=%s'"
                                          (*tramp-terminal-type*)
                                          tramp-initial-end-of-output))
                                       ("%l") ("\"")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))))
       (tramp--add-method
        `("pscp"
          (tramp-login-program        "plink")
          (tramp-login-args           (("-l" "%u") ("-P" "%p") ("-ssh") ("%c")
                                       ("-t") ("%h") ("\"")
                                       (,(format
                                          "env 'TERM=%s' 'PROMPT_COMMAND=' 'PS1=%s'"
                                          (*tramp-terminal-type*)
                                          tramp-initial-end-of-output))
                                       ("%l") ("\"")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-copy-program         "pscp")
          (tramp-copy-args            (("-l" "%u") ("-P" "%p") ("-scp") ("%c")
                                       ("-p" "%k") ("-q") ("-r")))
          (tramp-copy-keep-date       #t)
          (tramp-copy-recursive       #t)))
       (tramp--add-method
        `("psftp"
          (tramp-login-program        "plink")
          (tramp-login-args           (("-l" "%u") ("-P" "%p") ("-ssh") ("%c")
                                       ("-t") ("%h") ("\"")
                                       (,(format
                                          "env 'TERM=%s' 'PROMPT_COMMAND=' 'PS1=%s'"
                                          (*tramp-terminal-type*)
                                          tramp-initial-end-of-output))
                                       ("%l") ("\"")))
          (tramp-remote-shell         ,tramp-default-remote-shell)
          (tramp-remote-shell-login   ("-l"))
          (tramp-remote-shell-args    ("-c"))
          (tramp-copy-program         "pscp")
          (tramp-copy-args            (("-l" "%u") ("-P" "%p") ("-sftp") ("%c")
                                       ("-p" "%k")))
          (tramp-copy-keep-date       #t)))

       (add-to-list *tramp-default-method-alist*
                    (list (*tramp-local-host-regexp*)
                          (rx bos (literal tramp-root-id-string) eos)
                          "su"))

       (add-to-list *tramp-default-user-alist*
                    (list (rx bos (| "su" "sudo" "doas") eos)
                          #f tramp-root-id-string))
       (add-to-list *tramp-default-user-alist*
                    (list (rx bos (| "rcp" "remcp" "rsh" "telnet") eos)
                          #f (user-login-name)))))

    (define tramp-default-copy-file-name '(("%u" "@") ("%h" ":") ("%f"))
      )

    ;;------------------------------------------------------------------
    ;; Completion function alists.
    ;;------------------------------------------------------------------

    (define tramp-completion-function-alist-rsh
      '((tramp-parse-rhosts "/etc/hosts.equiv")
        (tramp-parse-rhosts "~/.rhosts"))
      )

    (define tramp-completion-function-alist-ssh
      (list
       (list 'tramp-parse-rhosts "/etc/hosts.equiv")
       (list 'tramp-parse-rhosts "/etc/shosts.equiv")
       (list 'tramp-parse-shosts
             (expand-file-name
              "ssh/ssh_known_hosts"
              (or (and (eq? system-type 'windows-nt) (getenv "ProgramData"))
                  "/etc/")))
       (list 'tramp-parse-sconfig
             (expand-file-name
              "ssh/ssh_config"
              (or (and (eq? system-type 'windows-nt) (getenv "ProgramData"))
                  "/etc/")))
       (list 'tramp-parse-shostkeys "/etc/ssh2/hostkeys")
       (list 'tramp-parse-sknownhosts "/etc/ssh2/knownhosts")
       (list 'tramp-parse-rhosts "~/.rhosts")
       (list 'tramp-parse-rhosts "~/.shosts")
       (list 'tramp-parse-shosts
             (expand-file-name
              ".ssh/known_hosts"
              (or (and (eq? system-type 'windows-nt) (getenv "USERPROFILE"))
                  "~/")))
       (list 'tramp-parse-sconfig
             (expand-file-name
              ".ssh/config"
              (or (and (eq? system-type 'windows-nt) (getenv "USERPROFILE"))
                  "~/")))
       (list 'tramp-parse-shostkeys "~/.ssh2/hostkeys")
       (list 'tramp-parse-sknownhosts "~/.ssh2/knownhosts"))
      )

    (define tramp-completion-function-alist-telnet
      '((tramp-parse-hosts "/etc/hosts"))
      )

    (define tramp-completion-function-alist-su
      '((tramp-parse-passwd "/etc/passwd"))
      )

    (define tramp-completion-function-alist-sg
      '((tramp-parse-etc-group "/etc/group"))
      )

    (define tramp-completion-function-alist-putty
      (list
       (list 'tramp-parse-putty
             (if (eq? system-type 'windows-nt)
                 "HKEY_CURRENT_USER\\Software\\SimonTatham\\PuTTY\\Sessions"
                 "~/.putty/sessions")))
      )

    (tramp--with-startup
     (lambda ()
       (tramp-set-completion-function "rcp" tramp-completion-function-alist-rsh)
       (tramp-set-completion-function "remcp" tramp-completion-function-alist-rsh)
       (tramp-set-completion-function "scp" tramp-completion-function-alist-ssh)
       (tramp-set-completion-function "scpx" tramp-completion-function-alist-ssh)
       (tramp-set-completion-function "rsync" tramp-completion-function-alist-ssh)
       (tramp-set-completion-function "rsh" tramp-completion-function-alist-rsh)
       (tramp-set-completion-function "remsh" tramp-completion-function-alist-rsh)
       (tramp-set-completion-function "ssh" tramp-completion-function-alist-ssh)
       (tramp-set-completion-function "sshx" tramp-completion-function-alist-ssh)
       (tramp-set-completion-function
        "telnet" tramp-completion-function-alist-telnet)
       (tramp-set-completion-function "su" tramp-completion-function-alist-su)
       (tramp-set-completion-function "sudo" tramp-completion-function-alist-su)
       (tramp-set-completion-function "doas" tramp-completion-function-alist-su)
       (tramp-set-completion-function "sg" tramp-completion-function-alist-sg)
       (tramp-set-completion-function "plink" tramp-completion-function-alist-ssh)
       (tramp-set-completion-function
        "plinkx" tramp-completion-function-alist-putty)
       (tramp-set-completion-function "pscp" tramp-completion-function-alist-ssh)
       (tramp-set-completion-function "psftp" tramp-completion-function-alist-ssh)))

    ;;------------------------------------------------------------------
    ;; Optional method enablers.
    ;;------------------------------------------------------------------

    (define (tramp-enable-nc-method)
      "Enable \"ksu\" method."
      (tramp--add-method
       `("nc"
         (tramp-login-program        "telnet")
         (tramp-login-args           (("%h") ("%p") ("%n")))
         (tramp-remote-shell         ,tramp-default-remote-shell)
         (tramp-remote-shell-login   ("-l"))
         (tramp-remote-shell-args    ("-c"))
         (tramp-copy-program         "nc")
         (tramp-copy-args            (("-w" "1") ("-v") ("%h") ("%r")))
         (tramp-copy-file-name       (("%f")))
         (tramp-remote-copy-program  "nc")
         (tramp-remote-copy-args     (("-l") ("-p" "%r") ("%n")))))
      (add-to-list *tramp-default-user-alist*
                   (list (rx bos "nc" eos) #f (user-login-name)))
      (tramp-set-completion-function "nc" tramp-completion-function-alist-telnet))

    (define (tramp-enable-surs-method)
      "Enable \"surs\" method."
      (tramp--add-method
       `("surs"
         (tramp-login-program        "su-rs")
         (tramp-login-args           (("-") ("%u")))
         (tramp-remote-shell         ,tramp-default-remote-shell)
         (tramp-remote-shell-login   ("-l"))
         (tramp-remote-shell-args    ("-c"))
         (tramp-connection-timeout   10)))
      (add-to-list *tramp-default-user-alist*
                   (list (rx bos "surs" eos) #f tramp-root-id-string))
      (tramp-set-completion-function "surs" tramp-completion-function-alist-su))

    (define (tramp-enable-sudors-method)
      "Enable \"sudors\" method."
      (tramp--add-method
       `("sudors"
         (tramp-login-program        "sudo-rs")
         (tramp-login-args           (("-u" "%u") ("-s") ("%l")))
         (tramp-remote-shell         ,tramp-default-remote-shell)
         (tramp-remote-shell-login   ("-l"))
         (tramp-remote-shell-args    ("-c"))
         (tramp-connection-timeout   10)
         (tramp-session-timeout      300)
         (tramp-password-previous-hop #t)))
      (add-to-list *tramp-default-user-alist*
                   (list (rx bos "sudors" eos) #f tramp-root-id-string))
      (tramp-set-completion-function "sudors" tramp-completion-function-alist-su))

    (define (tramp-enable-run0-method)
      "Enable \"run0\" method."
      (tramp--add-method
       `("run0"
         (tramp-login-program        "run0")
         (tramp-login-args           (("--user" "%u")
                                      ("--background" "''") ("%l")))
         (tramp-remote-shell         ,tramp-default-remote-shell)
         (tramp-remote-shell-args    ("-c"))
         (tramp-connection-timeout   10)
         (tramp-session-timeout      300)
         (tramp-password-previous-hop #t)))
      (add-to-list *tramp-default-user-alist*
                   (list (rx bos "run0" eos) #f tramp-root-id-string))
      (tramp-set-completion-function "run0" tramp-completion-function-alist-su))

    (define (tramp-enable-ksu-method)
      "Enable \"ksu\" method."
      (tramp--add-method
       `("ksu"
         (tramp-login-program        "ksu")
         (tramp-login-args           (("%u") ("-q")))
         (tramp-remote-shell         ,tramp-default-remote-shell)
         (tramp-remote-shell-login   ("-l"))
         (tramp-remote-shell-args    ("-c"))
         (tramp-connection-timeout   10)))
      (add-to-list *tramp-default-user-alist*
                   (list (rx bos "ksu" eos) #f tramp-root-id-string))
      (tramp-set-completion-function "ksu" tramp-completion-function-alist-su))

    (define (tramp-enable-krlogin-method)
      "Enable \"krlogin\" method."
      (tramp--add-method
       `("krlogin"
         (tramp-login-program        "krlogin")
         (tramp-login-args           (("%h") ("-l" "%u") ("-x")))
         (tramp-remote-shell         ,tramp-default-remote-shell)
         (tramp-remote-shell-login   ("-l"))
         (tramp-remote-shell-args    ("-c"))))
      (add-to-list *tramp-default-user-alist*
                   (list (rx bos "krlogin" eos) #f (user-login-name)))
      (tramp-set-completion-function
       "krlogin" tramp-completion-function-alist-rsh))

    (define (tramp-enable-fcp-method)
      "Enable \"fcp\" method."
      (tramp--add-method
       `("fcp"
         (tramp-login-program        "fsh")
         (tramp-login-args           (("%h") ("-l" "%u") ("sh" "-i")))
         (tramp-remote-shell         ,tramp-default-remote-shell)
         (tramp-remote-shell-login   ("-l"))
         (tramp-remote-shell-args    ("-i") ("-c"))
         (tramp-copy-program         "fcp")
         (tramp-copy-args            (("-p" "%k")))
         (tramp-copy-keep-date       #t)))
      (add-to-list *tramp-default-user-alist*
                   (list (rx bos "fcp" eos) #f (user-login-name)))
      (tramp-set-completion-function "fcp" tramp-completion-function-alist-ssh))

    (define-custom *tramp-sh-extra-args*
      (list (cons (rx (| bos "/") "bash" eos)
                  "-noediting -norc -noprofile")
            (cons (rx (| bos "/") "zsh" eos)
                  "-f +Z -V"))
      "Alist specifying extra arguments to pass to the remote shell.
Entries are (REGEXP . ARGS) where REGEXP is a regular expression
matching the shell file name and ARGS is a string specifying the
arguments.  These arguments shall disable line editing, see
`tramp-open-shell'.

This variable is only used when Tramp needs to start up another shell
for tilde expansion.  The extra arguments should typically prevent the
shell from reading its init file."
      :group 'tramp
      :version "30.1"
      :type '(alist :key-type regexp :value-type string)
      :link '(info-link :tag "Tramp manual" "(tramp) Remote shell setup"))

    (define tramp-actions-before-shell
      '((tramp-keyboard-interactive-authentication-prompt-regexp
         tramp-action-ignore-message)
        (tramp-login-prompt-regexp tramp-action-login)
        (tramp-password-prompt-regexp tramp-action-password)
        (tramp-otp-password-prompt-regexp tramp-action-otp-password)
        (tramp-fingerprint-prompt-regexp tramp-action-fingerprint)
        (tramp-wrong-passwd-regexp tramp-action-permission-denied)
        (shell-prompt-pattern tramp-action-succeed)
        (tramp-shell-prompt-pattern tramp-action-succeed)
        (tramp-yesno-prompt-regexp tramp-action-yesno)
        (tramp-yn-prompt-regexp tramp-action-yn)
        (tramp-terminal-prompt-regexp tramp-action-terminal)
        (tramp-antispoof-regexp tramp-action-confirm-message)
        (tramp-security-key-confirm-regexp tramp-action-show-and-confirm-message)
        (tramp-security-key-pin-regexp tramp-action-otp-password)
        (tramp-process-alive-regexp tramp-action-process-alive))
      )

    (define tramp-actions-copy-out-of-band
      '((tramp-keyboard-interactive-authentication-prompt-regexp
         tramp-action-ignore-message)
        (tramp-password-prompt-regexp tramp-action-password)
        (tramp-otp-password-prompt-regexp tramp-action-otp-password)
        (tramp-wrong-passwd-regexp tramp-action-permission-denied)
        (tramp-copy-failed-regexp tramp-action-permission-denied)
        (tramp-security-key-confirm-regexp
         tramp-action-show-and-confirm-message)
        (tramp-security-key-pin-regexp tramp-action-otp-password)
        (tramp-process-alive-regexp tramp-action-out-of-band)))
      
    ;;------------------------------------------------------------------
    ;; Remote shell scripts and helper programs.
    ;;------------------------------------------------------------------

    (define tramp-uudecode
      "(echo begin 600 %t; tail -n +2) | uudecode\ncat %t\nrm -f %t")

    (define tramp-readlink-file-truename
      "if %m -h \"$1\"; then echo t; else echo nil; fi\n%r \"$1\"")

    (define tramp-perl-file-truename
      "%p -e '\nuse File::Spec;\nuse Cwd \"realpath\";\n\nsub myrealpath {\n    my ($file) = @_;\n    return realpath($file) if (-e $file || -l $file);\n}\n\nsub recursive {\n    my ($volume, @dirs) = @_;\n    my $real = myrealpath(File::Spec->catpath(\n                   $volume, File::Spec->catdir(@dirs), \"\"));\n    if ($real) {\n        my ($vol, $dir) = File::Spec->splitpath($real, 1);\n        return ($vol, File::Spec->splitdir($dir));\n    }\n    else {\n        my $last = pop(@dirs);\n        ($volume, @dirs) = recursive($volume, @dirs);\n        push(@dirs, $last);\n        return ($volume, @dirs);\n    }\n}\n\n$result = myrealpath($ARGV[0]);\nif (!$result) {\n    my ($vol, $dir) = File::Spec->splitpath($ARGV[0], 1);\n    ($vol, @dirs) = recursive($vol, File::Spec->splitdir($dir));\n\n    $result = File::Spec->catpath($vol, File::Spec->catdir(@dirs), \"\");\n}\n\nif (-l $ARGV[0]) {\n    print \"t\\n\";\n    }\nelse {\n    print \"nil\\n\";\n    }\n\n$result =~ s/\"/\\\\\"/g;\nprint \"\\\"$result\\\"\\n\";\n' \"$1\" %n")

    (define tramp-perl-file-name-all-completions
      "%p -e '\n$dir = $ARGV[0];\nif ($dir ne \"/\") {\n  $dir =~ s#/+$##;\n}\nopendir(d, $dir) || die(\"$dir: $!\\nfail\\n\");\n@files = readdir(d); closedir(d);\nprint \"(\\n\";\nforeach $f (@files) {\n  ($p = $f) =~ s/\\\"/\\\\\\\"/g;\n  ($q = \"$dir/$f\") =~ s/\\\"/\\\\\\\"/g;\n  print \"(\\\"$q\\\"\",\n    ((-e \"$q\") ? \" t\" : \" nil\"),\n    ((-r \"$q\") ? \" t\" : \" nil\"),\n    ((-d \"$q\") ? \" t\" : \" nil\"),\n    ((-x \"$q\") ? \" t\" : \" nil\"),\n    \")\\n\";\n}\nprint \")\\n\";\n' \"$1\" %n")

    (define tramp-shell-print-quoted-string
      "quoted=`echo \"$1\" | sed -e \"s/\\\"/\\\\\\\\\\\\\\\\\\\"/g\"`\nprintf \"\\\"%%s\\\"\" \"$quoted\"")

    (define tramp-shell-file-name-all-completions
      "cd \"$1\" 2>&1; %l -a %n | while IFS= read file; do\n  quoted=`echo \"$1/$file\" | sed -e \"s#//#/#g\"`\n  printf \"%%s\\n\" \"$quoted\"\ndone | %b")

    (define tramp-perl-file-attributes
      "%p -e '\n@stat = lstat($ARGV[0]);\nif (!@stat) {\n    print \"nil\\n\";\n    exit 0;\n}\nif (($stat[2] & 0170000) == 0120000)\n{\n    $type = readlink($ARGV[0]);\n    $type =~ s/\"/\\\\\"/g;\n    $type = \"\\\"$type\\\"\";\n}\nelsif (($stat[2] & 0170000) == 040000)\n{\n    $type = \"t\";\n}\nelse\n{\n    $type = \"nil\"\n};\nprintf(\n    \"(%%s %%u (%%s . %%u) (%%s . %%u) (%%u %%u) (%%u %%u) (%%u %%u) %%u %%u t %%u -1)\\n\",\n    $type,\n    $stat[3],\n    \"\\\"\" . getpwuid($stat[4]) . \"\\\"\",\n    $stat[4],\n    \"\\\"\" . getgrgid($stat[5]) . \"\\\"\",\n    $stat[5],\n    $stat[8] >> 16 & 0xffff,\n    $stat[8] & 0xffff,\n    $stat[9] >> 16 & 0xffff,\n    $stat[9] & 0xffff,\n    $stat[10] >> 16 & 0xffff,\n    $stat[10] & 0xffff,\n    $stat[7],\n    $stat[2],\n    $stat[1]\n);' \"$1\" %n")

    (define tramp-ls-file-attributes
      "%s -ild %s \"$1\" || return\n%s -lnd%s %s \"$1\"")

    (define tramp-perl-directory-files-and-attributes
      "%p -e '\nchdir($ARGV[0]) or printf(\"\\\"Cannot change to $ARGV[0]: $''!''\\\"\\n\"), exit();\nopendir(DIR,\".\") or printf(\"\\\"Cannot open directory $ARGV[0]: $''!''\\\"\\n\"), exit();\n@list = readdir(DIR);\nclosedir(DIR);\n$n = scalar(@list);\nprintf(\"(\\n\");\nfor($i = 0; $i < $n; $i++)\n{\n    $filename = $list[$i];\n    @stat = lstat($filename);\n    if (($stat[2] & 0170000) == 0120000)\n    {\n        $type = readlink($filename);\n        $type =~ s/\"/\\\\\"/g;\n        $type = \"\\\"$type\\\"\";\n    }\n    elsif (($stat[2] & 0170000) == 040000)\n    {\n        $type = \"t\";\n    }\n    else\n    {\n        $type = \"nil\"\n    };\n    $filename =~ s/\"/\\\\\"/g;\n    printf(\n        \"(\\\"%%s\\\" %%s %%u (%%s . %%u) (%%s . %%u) (%%u %%u) (%%u %%u) (%%u %%u) %%u %%u t %%u -1)\\n\",\n        $filename,\n        $type,\n        $stat[3],\n        \"\\\"\" . getpwuid($stat[4]) . \"\\\"\",\n        $stat[4],\n        \"\\\"\" . getgrgid($stat[5]) . \"\\\"\",\n        $stat[5],\n        $stat[8] >> 16 & 0xffff,\n        $stat[8] & 0xffff,\n        $stat[9] >> 16 & 0xffff,\n        $stat[9] & 0xffff,\n        $stat[10] >> 16 & 0xffff,\n        $stat[10] & 0xffff,\n        $stat[7],\n        $stat[2],\n        $stat[1]);\n}\nprintf(\")\\n\");' \"$1\" %n")

    (define tramp-perl-id
      "%p -e '\nuse strict;\nuse warnings;\nuse POSIX qw(getgroups);\n\nmy ( $uid, $user ) = ( $>, scalar getpwuid $> );\nmy ( $gid, $group ) = ( $), scalar getgrgid $) );\nmy @groups = map { $_ . \"(\" . getgrgid ($_) . \")\" } getgroups ();\n\nprintf \"uid=%%d(%%s) gid=%%d(%%s) groups=%%s\\n\",\n  $uid, $user, $gid, $group, join \",\", @groups;' %n")

    (define tramp-python-id
      "%y -c '\nimport os, pwd, grp;\n\ndef idform(id):\n  return \"{:d}({:s})\".format(id, grp.getgrgid(id)[0]);\n\nuid = os.getuid();\nuser = pwd.getpwuid(uid)[0];\ngid = os.getgid();\ngroup = grp.getgrgid(gid)[0]\ngroups = map(idform, os.getgrouplist(user, gid));\n\nprint(\"uid={:d}({:s}) gid={:d}({:s}) groups={:s}\"\n      .format(uid, user, gid, group, \",\".join(groups)));' %n")

    (define tramp-perl-encode-with-module
      "%p -MMIME::Base64 -0777 -ne 'print encode_base64($_)' %n")

    (define tramp-perl-decode-with-module
      "%p -MMIME::Base64 -0777 -ne 'print decode_base64($_)' %n")

    (define tramp-perl-encode
      "%p -e '\nuse strict;\n\nmy %%trans = do {\n    my $i = 0;\n    map {(substr(unpack(q(B8), chr $i++), 2, 6), $_)}\n      split //, q(ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/);\n};\nmy $data;\n\n# We read in chunks of 54 bytes, to generate output lines\n# of 72 chars (plus end of line)\nwhile (read STDIN, $data, 54) {\n    my $pad = q();\n\n    # Only for the last chunk, and only if did not fill the last\n    # three-byte packet\n    if (eof) {\n        my $mod = length($data) %% 3;\n        $pad = q(=) x (3 - $mod) if $mod;\n    }\n\n    # Not the fastest method, but it is simple: unpack to binary string, split\n    # by groups of 6 bits and convert back from binary to byte; then map into\n    # the translation table\n    print\n      join q(),\n        map($trans{$_},\n            (substr(unpack(q(B*), $data) . q(00000), 0, 432) =~ /....../g)),\n              $pad,\n                qq(\\n);\n}' %n")

    (define tramp-perl-decode
      "%p -e '\nuse strict;\n\nmy %%trans = do {\n    my $i = 0;\n    map {($_, substr(unpack(q(B8), chr $i++), 2, 6))}\n      split //, q(ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/)\n};\n\nmy %%bytes = map {(unpack(q(B8), chr $_), chr $_)} 0 .. 255;\n\nbinmode(\\*STDOUT);\n\n# We are going to accumulate into $pending to accept any line length\n# (we do not check they are <= 76 chars as the RFC says)\nmy $pending = q();\n\nwhile (my $data = <STDIN>) {\n    chomp $data;\n\n    # If we find one or two =, we have reached the end and\n    # any following data is to be discarded\n    my $finished = $data =~ s/(==?).*/$1/;\n    $pending .= $data;\n\n    my $len = length($pending);\n    my $chunk = substr($pending, 0, $len & ~3);\n    $pending = substr($pending, $len & ~3 + 1);\n\n    # Easy method: translate from chars to (pregenerated) six-bit packets, join,\n    # split in 8-bit chunks and convert back to char.\n    print join q(),\n      map $bytes{$_},\n        ((join q(), map {$trans{$_} || q()} split //, $chunk) =~ /......../g);\n\n    last if $finished;\n}' %n")

    (define tramp-perl-pack
      "%p -e 'binmode STDIN; binmode STDOUT; print pack(q{u*}, join q{}, <>)' %n")

    (define tramp-perl-unpack
      "%p -e 'binmode STDIN; binmode STDOUT; print unpack(q{u*}, join q{}, <>)' %n")

    (define tramp-hexdump-encode
      "%h -v -e '16/1 \" %%02x\" \"\\n\"'")

    (define tramp-awk-encode
      "%a '\\\nBEGIN {\n  b64 = \"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/\"\n  b16 = \"0123456789abcdef\"\n}\n{\n  for (c=1; c<=length($0); c++) {\n    d=index(b16, substr($0,c,1))\n    if (d--) {\n      for (b=1; b<=4; b++) {\n        o=o*2+int(d/8); d=(d*2)%%16\n        if (++obc==6) {\n          printf substr(b64,o+1,1)\n          if (++rc>75) { printf \"\\n\"; rc=0 }\n          obc=0; o=0\n        }\n      }\n    }\n  }\n}\nEND {\n  if (obc) {\n    tail=(obc==2) ? \"==\\n\" : \"=\\n\"\n    while (obc++<6) { o=o*2 }\n    printf \"%%c\", substr(b64,o+1,1)\n  } else {\n    tail=\"\\n\"\n  }\n  printf tail\n}'")

    (define tramp-od-encode
      "%o -v -t x1 -A n")

    (define tramp-awk-decode
      "%a '\\\nBEGIN {\n  b64 = \"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/\"\n}\n{\n  for (i=1; i<=length($0); i++) {\n    c=index(b64, substr($0,i,1))\n    if(c--) {\n      for(b=0; b<6; b++) {\n        o=o*2+int(c/32); c=(c*2)%%64\n        if(++obc==8) {\n          if (o) {\n            printf \"%%c\", o\n          } else {\n            system(\"dd if=/dev/zero bs=1 count=1 %n\")\n          }\n          obc=0; o=0\n        }\n      }\n    }\n  }\n}'")

    (define tramp-bundle-read-file-names
      "printf \"(\\n\"\nwhile IFS= read file; do\n  printf \"(\"; %k \"$file\"\n  if %q \"$file\"; then printf \" %%s\" t; else printf \" %%s\" nil; fi\n  if %m -r \"$file\"; then printf \" %%s\" t; else printf \" %%s\" nil; fi\n  if %m -d \"$file\"; then printf \" %%s\" t; else printf \" %%s\" nil; fi\n  if %m -x \"$file\"; then printf \" %%s)\\n\" t; else printf \" %%s)\\n\" nil; fi\ndone\nprintf \")\\n\"")

    (define tramp-stat-file-attributes
      (format
       (concat
        "(%%s -c"
        " '((%s%%%%N%s) %%%%h (%s%%%%U%s . %%%%u) (%s%%%%G%s . %%%%g)"
        " %%%%X %%%%Y %%%%Z %%%%s %s%%%%A%s t %%%%i -1)' \"$1\" %%n || echo nil) |"
        " sed -e 's/\"/\\\\\"/g' -e 's/%s/\"/g'")
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-quoted-marker))

    (define tramp-stat-file-attributes-with-selinux
      (format
       (concat
        "(%%s -c"
        " '((%s%%%%N%s) %%%%h (%s%%%%U%s . %%%%u) (%s%%%%G%s . %%%%g)"
        " %%%%X %%%%Y %%%%Z %%%%s %s%%%%A%s t %%%%i -1 %s%%%%C%s)'"
        " \"$1\" %%n || echo nil) |"
        " sed -e 's/\"/\\\\\"/g' -e 's/%s/\"/g'")
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-quoted-marker))

    (define tramp-stat-directory-files-and-attributes
      (format
       (concat
        "cd \"$1\" && echo \"(\"; (%%l -a | tr '\\n\\r' '\\000\\000' |"
        " xargs -0 %%s -c"
        " '(%s%%%%n%s (%s%%%%N%s) %%%%h (%s%%%%U%s . %%%%u) (%s%%%%G%s . %%%%g) %%%%X %%%%Y %%%%Z %%%%s %s%%%%A%s t %%%%i -1)'"
        " -- %%n | sed -e 's/\"/\\\\\"/g' -e 's/%s/\"/g'); echo \")\"")
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-quoted-marker))

    (define tramp-stat-directory-files-and-attributes-with-selinux
      (format
       (concat
        "cd \"$1\" && echo \"(\"; (%%l -a | tr '\\n\\r' '\\000\\000' |"
        " xargs -0 %%s -c"
        " '(%s%%%%n%s (%s%%%%N%s) %%%%h (%s%%%%U%s . %%%%u) (%s%%%%G%s . %%%%g) %%%%X %%%%Y %%%%Z %%%%s %s%%%%A%s t %%%%i -1 %s%%%%C%s)'"
        " -- %%n | sed -e 's/\"/\\\\\"/g' -e 's/%s/\"/g'); echo \")\"")
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-marker tramp-stat-marker
       tramp-stat-quoted-marker))

    (define tramp-hexdump-awk-encode
      (format "%s | %s" tramp-hexdump-encode tramp-awk-encode))

    (define tramp-od-awk-encode
      (format "%s | %s" tramp-od-encode tramp-awk-encode))

    (define tramp-sh-file-name-handler-alist
      '(
        (abbreviate-file-name . tramp-handle-abbreviate-file-name)
        (access-file . tramp-handle-access-file)
        (add-name-to-file . tramp-sh-handle-add-name-to-file)
        (copy-directory . tramp-sh-handle-copy-directory)
        (copy-file . tramp-sh-handle-copy-file)
        (delete-directory . tramp-sh-handle-delete-directory)
        (delete-file . tramp-sh-handle-delete-file)
        (directory-file-name . tramp-handle-directory-file-name)
        (directory-files . tramp-handle-directory-files)
        (directory-files-and-attributes . tramp-sh-handle-directory-files-and-attributes)
        (dired-compress-file . tramp-sh-handle-dired-compress-file)
        (dired-uncache . tramp-handle-dired-uncache)
        (exec-path . tramp-sh-handle-exec-path)
        (expand-file-name . tramp-sh-handle-expand-file-name)
        (file-accessible-directory-p . tramp-handle-file-accessible-directory-p)
        (file-acl . tramp-sh-handle-file-acl)
        (file-attributes . tramp-sh-handle-file-attributes)
        (file-directory-p . tramp-sh-handle-file-directory-p)
        (file-equal-p . tramp-handle-file-equal-p)
        (file-executable-p . tramp-sh-handle-file-executable-p)
        (file-exists-p . tramp-sh-handle-file-exists-p)
        (file-group-gid . tramp-handle-file-group-gid)
        (file-in-directory-p . tramp-handle-file-in-directory-p)
        (file-local-copy . tramp-sh-handle-file-local-copy)
        (file-locked-p . tramp-handle-file-locked-p)
        (file-modes . tramp-handle-file-modes)
        (file-name-all-completions . tramp-sh-handle-file-name-all-completions)
        (file-name-as-directory . tramp-handle-file-name-as-directory)
        (file-name-case-insensitive-p . tramp-handle-file-name-case-insensitive-p)
        (file-name-completion . tramp-handle-file-name-completion)
        (file-name-directory . tramp-handle-file-name-directory)
        (file-name-nondirectory . tramp-handle-file-name-nondirectory)
        (file-newer-than-file-p . tramp-handle-file-newer-than-file-p)
        (file-notify-add-watch . tramp-sh-handle-file-notify-add-watch)
        (file-notify-rm-watch . tramp-handle-file-notify-rm-watch)
        (file-notify-valid-p . tramp-handle-file-notify-valid-p)
        (file-ownership-preserved-p . tramp-sh-handle-file-ownership-preserved-p)
        (file-readable-p . tramp-sh-handle-file-readable-p)
        (file-regular-p . tramp-handle-file-regular-p)
        (file-remote-p . tramp-handle-file-remote-p)
        (file-selinux-context . tramp-sh-handle-file-selinux-context)
        (file-symlink-p . tramp-handle-file-symlink-p)
        (file-system-info . tramp-sh-handle-file-system-info)
        (file-truename . tramp-sh-handle-file-truename)
        (file-user-uid . tramp-handle-file-user-uid)
        (file-writable-p . tramp-sh-handle-file-writable-p)
        (find-backup-file-name . tramp-handle-find-backup-file-name)
        (insert-directory . tramp-sh-handle-insert-directory)
        (insert-file-contents . tramp-handle-insert-file-contents)
        (list-system-processes . tramp-handle-list-system-processes)
        (load . tramp-handle-load)
        (lock-file . tramp-handle-lock-file)
        (make-auto-save-file-name . tramp-handle-make-auto-save-file-name)
        (make-directory . tramp-sh-handle-make-directory)
        (make-lock-file-name . tramp-handle-make-lock-file-name)
        (make-nearby-temp-file . tramp-handle-make-nearby-temp-file)
        (make-process . tramp-sh-handle-make-process)
        (make-symbolic-link . tramp-sh-handle-make-symbolic-link)
        (memory-info . tramp-handle-memory-info)
        (process-attributes . tramp-handle-process-attributes)
        (process-file . tramp-sh-handle-process-file)
        (rename-file . tramp-sh-handle-rename-file)
        (set-file-acl . tramp-sh-handle-set-file-acl)
        (set-file-modes . tramp-sh-handle-set-file-modes)
        (set-file-selinux-context . tramp-sh-handle-set-file-selinux-context)
        (set-file-times . tramp-sh-handle-set-file-times)
        (set-visited-file-modtime . tramp-sh-handle-set-visited-file-modtime)
        (shell-command . tramp-handle-shell-command)
        (start-file-process . tramp-handle-start-file-process)
        (substitute-in-file-name . tramp-handle-substitute-in-file-name)
        (temporary-file-directory . tramp-handle-temporary-file-directory)
        (tramp-get-home-directory . tramp-sh-handle-get-home-directory)
        (tramp-get-remote-gid . tramp-sh-handle-get-remote-gid)
        (tramp-get-remote-groups . tramp-sh-handle-get-remote-groups)
        (tramp-get-remote-uid . tramp-sh-handle-get-remote-uid)
        (tramp-set-file-uid-gid . tramp-sh-handle-set-file-uid-gid)
        (unhandled-file-name-directory . ignore)
        (unlock-file . tramp-handle-unlock-file)
        (vc-registered . tramp-sh-handle-vc-registered)
        (verify-visited-file-modtime . tramp-sh-handle-verify-visited-file-modtime)
        (write-region . tramp-sh-handle-write-region))
      )
    ;;------------------------------------------------------------------
    ;; Shell option and quoting helpers (selected from later in
    ;; `tramp-sh.el'; placed here as a dependency slice until the
    ;; connection machinery is ported).
    ;;------------------------------------------------------------------

    (define (tramp-get-sh-extra-args shell)
      ;; GNU Emacs's `tramp-get-sh-extra-args' (`tramp-sh.el:4274').
      (let loop ((rest (*tramp-sh-extra-args*)))
        (cond ((not (pair? rest)) #f)
              ((string-match-p (caar rest) shell) (cdar rest))
              (else (loop (cdr rest))))))

    (define (tramp-ssh-option-exists-p vec option)
      ;; GNU Emacs's `tramp-ssh-option-exists-p' (`tramp-sh.el:4966').
      (with-tramp-connection-property #f option
        (zerop (tramp-call-process vec "ssh" #f #f #f
                                   "-G" "-o" option "0.0.0.1"))))

    (define (tramp-plink-option-exists-p vec option)
      ;; GNU Emacs's `tramp-plink-option-exists-p' (`tramp-sh.el:4976').
      (with-tramp-connection-property #f option
        (with-temp-buffer
          (tramp-call-process vec "plink" #f #t #f option)
          (not (string-match-p
                (rx (| (: "plink: unknown option \"" (literal option) "\"")
                       (: "plink: option \"" (literal option)
                          "\" not available in this tool")))
                (buffer-string))))))

    (define (tramp-ssh-or-plink-options vec)
      ;; GNU Emacs's `tramp-ssh-or-plink-options' (`tramp-sh.el:4991').
      (cond
       ((not (pair? (%assoc "%c" (tramp-get-method-parameter
                                  vec 'tramp-login-args))))
        "")
       ((string-match-p
         (rx "plink" (? ".exe") eol)
         (tramp-expand-args vec 'tramp-login-program))
        (string-append
         (if (eq? (*tramp-use-connection-share*) 'suppress)
             "-noshare" "-share")
         (if (tramp-plink-option-exists-p vec "-legacy-stdio-prompts")
             " -legacy-stdio-prompts"
             "")))
       ((and (eq? (*tramp-use-connection-share*) #t)
             (string? tramp-ssh-controlmaster-options))
        tramp-ssh-controlmaster-options)
       ((*tramp-use-connection-share*)
        (if (guard (e (#t #f))
              (not (tramp-ssh-option-exists-p
                    vec "ControlMaster=auto")))
            ""
            (guard (e (#t #f))
              (string-append
               "-o ControlMaster="
               (if (eq? (*tramp-use-connection-share*) 'suppress)
                   "no" "auto")
               " -o ControlPath="
               (if (eq? (*tramp-use-connection-share*) 'suppress)
                   "none"
                   (if (eq? system-type 'darwin)
                       (if (tramp-ssh-option-exists-p
                            vec "ControlPath=tramp.%C")
                           "tramp.%%C" "tramp.%%r@%%h:%%p")
                       (expand-file-name
                        (if (tramp-ssh-option-exists-p
                             vec "ControlPath=tramp.%C")
                            "tramp.%%C" "tramp.%%r@%%h:%%p")
                        (or (*small-temporary-file-directory*)
                            tramp-compat-temporary-file-directory))))
               (if (and (not (eq? (*tramp-use-connection-share*) 'suppress))
                        (tramp-ssh-option-exists-p vec "ControlPersist=no"))
                   " -o ControlPersist=no"
                   "")))))
       (else "")))

    (define (tramp-ssh-setenv-term vec)
      ;; GNU Emacs's `tramp-ssh-setenv-term' (`tramp-sh.el:5050').
      (cond
       ((not (pair? (%assoc "%w" (tramp-get-method-parameter
                                  vec 'tramp-login-args))))
        "")
       ((string? tramp-ssh-setenv-term-value)
        tramp-ssh-setenv-term-value)
       (else
        (set! tramp-ssh-setenv-term-value
              (if (tramp-ssh-option-exists-p
                   vec (format "SetEnv=\"TERM=%s\"" (*tramp-terminal-type*)))
                  (format " -o SetEnv=\"TERM=%s\"" (*tramp-terminal-type*))
                  ""))
        tramp-ssh-setenv-term-value)))

    (define (tramp-scp-strict-file-name-checking vec)
      ;; GNU Emacs's `tramp-scp-strict-file-name-checking'
      ;; (`tramp-sh.el:5068').
      (cond
       ((not (pair? (%assoc "%x" (tramp-get-method-parameter
                                  vec 'tramp-copy-args))))
        "")
       ((string? tramp-scp-strict-file-name-checking-value)
        tramp-scp-strict-file-name-checking-value)
       (else
        (set! tramp-scp-strict-file-name-checking-value "")
        (parameterize ((*case-fold-search* #t))
          (ignore-errors
            (when (executable-find "scp")
              (with-tramp-progress-reporter
                  vec 4 "Computing strict file name argument"
                (with-temp-buffer
                  (tramp-call-process vec "scp" #f #t #f "-T")
                  (goto-char (point-min))
                  (unless (search-forward-regexp
                           (rx (| "illegal" "unknown") " option -- T")
                           #f #t)
                    (set! tramp-scp-strict-file-name-checking-value "-T")))))))
        tramp-scp-strict-file-name-checking-value)))

    (define (tramp-scp-force-scp-protocol vec)
      ;; GNU Emacs's `tramp-scp-force-scp-protocol' (`tramp-sh.el:5095').
      (cond
       ((not (pair? (%assoc "%y" (tramp-get-method-parameter
                                  vec 'tramp-copy-args))))
        "")
       ((string? tramp-scp-force-scp-protocol-value)
        tramp-scp-force-scp-protocol-value)
       (else
        (set! tramp-scp-force-scp-protocol-value "")
        (parameterize ((*case-fold-search* #t))
          (ignore-errors
            (when (executable-find "scp")
              (with-tramp-progress-reporter
                  vec 4 "Computing force scp protocol argument"
                (with-temp-buffer
                  (tramp-call-process vec "scp" #f #t #f "-O")
                  (goto-char (point-min))
                  (unless (search-forward-regexp
                           (rx (| "illegal" "unknown") " option -- O")
                           #f #t)
                    (set! tramp-scp-force-scp-protocol-value "-O")))))))
        tramp-scp-force-scp-protocol-value)))

    (define (tramp-shell-case-fold string)
      ;; GNU Emacs's `tramp-shell-case-fold' (`tramp-sh.el:5644').
      (mapconcat
       (lambda (c)
         (let ((ch (integer->char c)))
           (if (equal? (downcase ch) (upcase ch))
               (make-string 1 ch)
               (list->string
                (list #\[ (downcase ch) (upcase ch) #\])))))
       string ""))

    (define (tramp-make-copy-file-name vec)
      ;; GNU Emacs's `tramp-make-copy-file-name' (`tramp-sh.el:5654').
      (let* ((method (tramp-file-name-method vec))
             (user (tramp-file-name-user vec))
             (host (tramp-file-name-host vec))
             (localname
              (directory-file-name (tramp-file-name-unquote-localname vec))))
        (when (string-match-p tramp-ipv6-regexp host)
          (set! host (format "[%s]" host)))
        (unless (string-match-p (rx (| "dockercp" "podmancp" "ftp") eos)
                                method)
          (set! localname (tramp-unquote-shell-quote-argument localname)))
        (string-join
         (apply tramp-expand-args vec
                'tramp-copy-file-name tramp-default-copy-file-name
                (list #\h (or host "") #\u (or user "") #\f localname))
         "")))

    (define (tramp-check-remote-uname vec regexp)
      ;; GNU Emacs's `tramp-check-remote-uname' (`tramp-sh.el:5694').
      (string-match-p regexp (tramp-get-connection-property vec "uname" "")))

    (define tramp-local-coding-commands
      (list (list 'b64 'base64-encode-region 'base64-decode-region)
            (list 'uu 'tramp-uuencode-region 'uudecode-decode-region)
            (list 'pack tramp-perl-pack tramp-perl-unpack)))

    (define tramp-remote-coding-commands
      '((b64 "base64" "base64 -d -i")
        (b64 "base64" "base64 -d")
        (b64 "openssl enc -base64" "openssl enc -d -base64")
        (b64 "mimencode -b" "mimencode -u -b")
        (b64 "mmencode -b" "mmencode -u -b")
        (b64 "recode data..base64" "recode base64..data")
        (b64 tramp-perl-encode-with-module tramp-perl-decode-with-module)
        (b64 tramp-perl-encode tramp-perl-decode)
        (b64 tramp-hexdump-awk-encode tramp-awk-decode)
        (b64 tramp-od-awk-encode tramp-awk-decode)
        (uu "uuencode xxx" "uudecode -o /dev/stdout" "test -c /dev/stdout")
        (uu "uuencode xxx" "uudecode -o -")
        (uu "uuencode xxx" "uudecode -p")
        (uu "uuencode xxx" tramp-uudecode)
        (pack tramp-perl-pack tramp-perl-unpack)))

    (define tramp-inline-compress-commands
      '(("env GZIP= gzip" "env GZIP= gzip -d")
        ("bzip2" "bzip2 -d")
        ("xz" "xz -d")
        ("zstd --rm" "zstd -d --rm")
        ("compress" "compress -d")))

    ;;------------------------------------------------------------------
    ;; Send-command stack (from `tramp-sh.el' 5486-5643; placed here as
    ;; a dependency slice before the connection machinery).
    ;;------------------------------------------------------------------

    (define (%tramp-sh-emacs-datum datum)
      ;; The remote shell/perl/stat scripts emit Elisp `nil` and `t`.
      ;; Scheme's reader returns them as symbols, while Emacs's `read`
      ;; returns nil and t.  Translate them recursively; a `nil` in the
      ;; tail of a list is the empty list, as Elisp's dotted syntax.
      (cond
       ((eq? datum 'nil) #f)
       ((eq? datum 't) #t)
       ((pair? datum)
        (let ((tail (cdr datum)))
          (if (eq? tail 'nil)
              (list (%tramp-sh-emacs-datum (car datum)))
              (cons (%tramp-sh-emacs-datum (car datum))
                    (%tramp-sh-emacs-datum tail)))))
       (else datum)))

    (define (tramp-sh--read-from-buffer)
      ;; Emacs's `(read (current-buffer))': read one datum and leave
      ;; point after it.  The reader is Scheme's (as in tramp.scm's
      ;; `%tramp-read-from-buffer'), with the scripts' Elisp `nil`/`t`
      ;; tokens translated by `%tramp-sh-emacs-datum'.
      (let* ((start (point))
             (result (read-from-string
                      (buffer-substring-no-properties start (point-max)))))
        (goto-char (+ start (cdr result)))
        (%tramp-sh-emacs-datum (car result))))

    (define (tramp-maybe-open-connection vec)
      ;; Port pending: the connection-setup tranche lands the real
      ;; `tramp-maybe-open-connection' (tramp-sh.el:5238).
      (error "tramp-maybe-open-connection is not ported yet: ~a" vec))

    (define (tramp-send-command vec command . rest)
      ;; GNU Emacs's `tramp-send-command' (`tramp-sh.el:5486').
      (let ((neveropen (if (pair? rest) (car rest) #f))
            (nooutput (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f)))
        (unless neveropen (tramp-maybe-open-connection vec))
        (let ((p (tramp-get-connection-process vec)))
          (when (tramp-get-connection-property p "remote-echo")
            (tramp-set-connection-property p "check-remote-echo" #t)
            (when (and (not (= 0 (string-length command)))
                       (string-equal (substring command -1) "\n"))
              (set! command (substring command 0 -1)))
            (set! command (format "%s%s%s" tramp-echo-mark command
                                  tramp-echo-mark)))
          (tramp-message vec 6 "%s" command)
          (tramp-send-string vec command)
          (unless nooutput (tramp-wait-for-output p)))))

    (define (tramp-wait-for-output proc . rest)
      ;; GNU Emacs's `tramp-wait-for-output' (`tramp-sh.el:5514').
      (let ((timeout (if (pair? rest) (car rest) #f)))
        (unless (buffer-live-p (process-buffer proc))
          (delete-process proc)
          (tramp-error
           proc 'remote-file-error "Process `%s' not available, try again" proc))
        (with-current-buffer (process-buffer proc)
          (let* ((regexp (rx (* (not (any "#$\n")))
                             (literal tramp-end-of-output)
                             (? (regexp ansi-color-control-seq-regexp))
                             (? "\r") eol))
                 (regexp1 (rx (| bol "\000") (regexp regexp)))
                 (found (tramp-wait-for-regexp proc timeout regexp1)))
            (if found
                (parameterize ((*inhibit-read-only* #t))
                  (goto-char (point-min))
                  (when (search-forward-regexp
                         (rx bol (+ nonl "\b") eol) (line-end-position) #t)
                    (forward-line 1)
                    (delete-region (point-min) (point)))
                  (when (tramp-search-regexp regexp)
                    (delete-region (point) (point-max))))
                (if timeout
                    (tramp-error
                     proc 'remote-file-error
                     "[[Remote prompt `%s' not found in %d secs]]"
                     tramp-end-of-output timeout)
                    (tramp-error
                     proc 'remote-file-error
                     "[[Remote prompt `%s' not found]]"
                     tramp-end-of-output)))
            found))))

    (define (tramp-send-command-and-check
             vec command . rest)
      ;; GNU Emacs's `tramp-send-command-and-check' (`tramp-sh.el:5559').
      (let ((subshell (if (pair? rest) (car rest) #f))
            (dont-suppress-err (if (and (pair? rest) (pair? (cdr rest)))
                                   (cadr rest) #f))
            (exit-status (if (and (pair? rest) (pair? (cdr rest))
                                  (pair? (cddr rest)))
                             (caddr rest) #f))
            (cmd #f) (data #f))
        (if (and (string? command)
                 (string-match
                  (rx (* nonl) "<<'" (literal tramp-end-of-heredoc) "'" (* nonl))
                  command))
            (begin
              (set! cmd (match-string 0 command))
              (set! data (substring command (match-end 0))))
            (set! cmd command))
        (tramp-send-command
         vec
         (concat (if subshell "( " "")
                 cmd
                 (if cmd
                     (if dont-suppress-err
                         "; " (format " 2>%s; " (tramp-get-remote-null-device vec)))
                     "")
                 "echo tramp_exit_status $?"
                 (if subshell " )" "")
                 data))
        (with-current-buffer (tramp-get-connection-buffer vec)
          (unless (tramp-search-regexp (rx "tramp_exit_status " (+ digit)))
            (tramp-error
             vec 'remote-file-error "Couldn't find exit status of `%s'" command))
          (skip-chars-forward "^ ")
          (let ((status (tramp-sh--read-from-buffer)))
            (let ((result (if exit-status status (zerop status))))
              (parameterize ((*inhibit-read-only* #t))
                (delete-region (match-beginning 0) (point-max)))
              result)))))

    (define (tramp-barf-unless-okay vec command fmt . args)
      ;; GNU Emacs's `tramp-barf-unless-okay' (`tramp-sh.el:5602').
      (or (tramp-send-command-and-check vec command)
          (apply tramp-error vec 'remote-file-error fmt args)))

    (define (tramp-send-command-and-read vec command . rest)
      ;; GNU Emacs's `tramp-send-command-and-read' (`tramp-sh.el:5609').
      (let ((noerror (if (pair? rest) (car rest) #f))
            (marker (if (and (pair? rest) (pair? (cdr rest)))
                        (cadr rest) #f)))
        (let ((ok (if noerror
                      (guard (e (#t #f))
                        (tramp-send-command-and-check vec command))
                      (tramp-barf-unless-okay
                       vec command "`%s' returns with error" command))))
          (if ok
              (with-current-buffer (tramp-get-connection-buffer vec)
                (goto-char (point-min))
                (when (string? marker)
                  (guard (e (#t
                             (unless noerror
                               (tramp-error
                                vec 'remote-file-error
                                "`%s' does not return the marker `%s': `%s'"
                                command marker (buffer-string)))
                             #f))
                    (search-forward-regexp marker)))
                (guard (e (#t
                           (unless noerror
                             (tramp-error
                              vec 'remote-file-error
                              "`%s' does not return a valid Lisp expression: `%s'"
                              command (buffer-string)))
                           #f))
                  (let ((result (tramp-sh--read-from-buffer)))
                    (when (search-forward-regexp (rx (not space))
                                                 (line-end-position) #t)
                      (error "trailing garbage"))
                    result)))
              #f))))


    ;;------------------------------------------------------------------
    ;; Connection machinery (`tramp-sh.el:3994-6300').  The remote
    ;; command getters that Emacs keeps at the end of the file are
    ;; included here as the same slice, in the file's order within it;
    ;; forward references between the procedures are resolved at run time.
    ;;------------------------------------------------------------------

    (define tramp-sunos-unames
      (rx (| "SunOS 5.10" "SunOS 5.11")))
    ;; ^ `tramp-sh.el:1430'.

    (define tramp-bsd-unames
      (rx (| "BSD" "DragonFly" "Darwin")))
    ;; ^ `tramp-sh.el:1433'.

    (define (%tramp-sh-script-value symbol)
      ;; Emacs reads a script constant stored as a symbol with
      ;; `(symbol-value SYMBOL)' (`tramp-sh.el:4837' and `:6237').  There is
      ;; no symbol-value for library variables here, so the script constants
      ;; used as values are looked up in this table.
      (let ((entry (assq symbol %tramp-sh-script-alist)))
        (if entry
            (cdr entry)
            (error "Unknown remote script: ~a" symbol))))

    (define %tramp-sh-script-alist
      (list (cons 'tramp-uudecode tramp-uudecode)
            (cons 'tramp-readlink-file-truename tramp-readlink-file-truename)
            (cons 'tramp-perl-file-truename tramp-perl-file-truename)
            (cons 'tramp-perl-file-name-all-completions
                  tramp-perl-file-name-all-completions)
            (cons 'tramp-shell-print-quoted-string
                  tramp-shell-print-quoted-string)
            (cons 'tramp-shell-file-name-all-completions
                  tramp-shell-file-name-all-completions)
            (cons 'tramp-perl-file-attributes tramp-perl-file-attributes)
            (cons 'tramp-stat-file-attributes tramp-stat-file-attributes)
            (cons 'tramp-stat-file-attributes-with-selinux
                  tramp-stat-file-attributes-with-selinux)
            (cons 'tramp-ls-file-attributes tramp-ls-file-attributes)
            (cons 'tramp-perl-directory-files-and-attributes
                  tramp-perl-directory-files-and-attributes)
            (cons 'tramp-stat-directory-files-and-attributes
                  tramp-stat-directory-files-and-attributes)
            (cons 'tramp-stat-directory-files-and-attributes-with-selinux
                  tramp-stat-directory-files-and-attributes-with-selinux)
            (cons 'tramp-perl-id tramp-perl-id)
            (cons 'tramp-python-id tramp-python-id)
            (cons 'tramp-perl-encode-with-module
                  tramp-perl-encode-with-module)
            (cons 'tramp-perl-decode-with-module
                  tramp-perl-decode-with-module)
            (cons 'tramp-perl-encode tramp-perl-encode)
            (cons 'tramp-perl-decode tramp-perl-decode)
            (cons 'tramp-perl-pack tramp-perl-pack)
            (cons 'tramp-perl-unpack tramp-perl-unpack)
            (cons 'tramp-hexdump-encode tramp-hexdump-encode)
            (cons 'tramp-awk-encode tramp-awk-encode)
            (cons 'tramp-hexdump-awk-encode tramp-hexdump-awk-encode)
            (cons 'tramp-od-encode tramp-od-encode)
            (cons 'tramp-od-awk-encode tramp-od-awk-encode)
            (cons 'tramp-awk-decode tramp-awk-decode)
            (cons 'tramp-bundle-read-file-names
                  tramp-bundle-read-file-names)))

    (define (tramp-sh--quoting-style-options vec)
      ;; GNU Emacs's `tramp-sh--quoting-style-options' (`tramp-sh.el:1436').
      (or
       (tramp-get-ls-command-with
        vec "--quoting-style=literal --show-control-chars")
       ;; ls on Solaris does not return an error in that case.  We've got
       ;; reports for "SunOS 5.11" so far.
       (if (not (tramp-check-remote-uname vec tramp-sunos-unames))
           (tramp-get-ls-command-with vec "-w")
           #f)
       ""))

    (define (tramp-expand-script vec script)
      ;; GNU Emacs's `tramp-expand-script' (`tramp-sh.el:3994').
      (catch 'wont-work
        (lambda ()
          (let* ((awk
                  (if (string-match-p (rx (| bol (not "%")) "%a") script)
                      (or (if vec (tramp-get-remote-awk vec)
                              (executable-find "awk"))
                          (throw 'wont-work #f))
                      #f))
                 (bundle
                  (if (string-match-p (rx (| bol (not "%")) "%b") script)
                      (begin
                        (tramp-maybe-send-script
                         vec tramp-bundle-read-file-names
                         "tramp_bundle_read_file_names")
                        "tramp_bundle_read_file_names")
                      #f))
                 (hdmp
                  (if (string-match-p (rx (| bol (not "%")) "%h") script)
                      (or (if vec (tramp-get-remote-hexdump vec)
                              (executable-find "hexdump"))
                          (throw 'wont-work #f))
                      #f))
                 (dev
                  (if (string-match-p (rx (| bol (not "%")) "%n") script)
                      (or (if vec
                              (concat "2>" (tramp-get-remote-null-device vec))
                              (if (eq? system-type 'windows-nt)
                                  ""
                                  (concat "2>" null-device)))
                          (throw 'wont-work #f))
                      #f))
                 (lispy
                  (if (string-match-p (rx (| bol (not "%")) "%k") script)
                      (begin
                        (tramp-maybe-send-script
                         vec tramp-shell-print-quoted-string
                         "tramp_shell_print_quoted_string")
                        "tramp_shell_print_quoted_string")
                      #f))
                 (ls
                  (if (string-match-p (rx (| bol (not "%")) "%l") script)
                      (format "%s %s"
                              (or (tramp-get-ls-command vec)
                                  (throw 'wont-work #f))
                              (tramp-sh--quoting-style-options vec))
                      #f))
                 (test
                  (if (string-match-p (rx (| bol (not "%")) "%m") script)
                      (or (tramp-get-test-command vec)
                          (throw 'wont-work #f))
                      #f))
                 (test-e
                  (if (string-match-p (rx (| bol (not "%")) "%q") script)
                      (or (tramp-get-file-exists-command vec)
                          (throw 'wont-work #f))
                      #f))
                 (od
                  (if (string-match-p (rx (| bol (not "%")) "%o") script)
                      (or (if vec (tramp-get-remote-od vec)
                              (executable-find "od"))
                          (throw 'wont-work #f))
                      #f))
                 (perl
                  (if (string-match-p (rx (| bol (not "%")) "%p") script)
                      (or (if vec (tramp-get-remote-perl vec)
                              (executable-find "perl"))
                          (throw 'wont-work #f))
                      #f))
                 (python
                  (if (string-match-p (rx (| bol (not "%")) "%y") script)
                      (or (if vec (tramp-get-remote-python vec)
                              (executable-find "python"))
                          (throw 'wont-work #f))
                      #f))
                 (readlink
                  (if (string-match-p (rx (| bol (not "%")) "%r") script)
                      (format "%s %s"
                              (or (if vec (tramp-get-remote-readlink vec)
                                      (executable-find "readlink"))
                                  (throw 'wont-work #f))
                              "--canonicalize-missing")
                      #f))
                 (stat
                  (if (string-match-p (rx (| bol (not "%")) "%s") script)
                      (or (if vec (tramp-get-remote-stat vec)
                              (executable-find "stat"))
                          (throw 'wont-work #f))
                      #f))
                 (tmp
                  (if (string-match-p (rx (| bol (not "%")) "%t") script)
                      (or (if vec
                              (tramp-file-local-name
                               (tramp-make-tramp-temp-name vec))
                              (tramp-compat-make-temp-name))
                          (throw 'wont-work #f))
                      #f)))
            (format-spec
             script
             (format-spec-make
              #\a awk #\b bundle #\h hdmp #\k lispy #\l ls #\m test
              #\n dev #\o od #\p perl #\q test-e #\r readlink #\s stat
              #\t tmp #\y python))))
        (lambda (key . args) #f)))

    (define (tramp-maybe-send-script vec script name)
      ;; GNU Emacs's `tramp-maybe-send-script' (`tramp-sh.el:4085').
      (let ((scripts
             (tramp-get-connection-property
              (tramp-get-connection-process vec) "scripts")))
        (unless (member name (or scripts '()))
          (with-tramp-progress-reporter
              vec 5 (format-message "Sending script `%s'" name)
            ;; In bash, leading TABs like in `tramp-bundle-read-file-names'
            ;; could result in unwanted command expansion.  Avoid this.
            (set! script
                  (string-replace (make-string 1 #\tab)
                                  (make-string 8 #\space)
                                  script))
            ;; Expand format specifiers.
            (set! script (tramp-expand-script vec script))
            (unless script
              (tramp-error
               vec 'remote-file-error
               (format "Script %s is not applicable on remote host" name)))
            ;; Send it.
            (tramp-barf-unless-okay
             vec
             (format "%s () {\n%s\n}" name script)
             "Script %s sending failed" name)
            (tramp-set-connection-property
             (tramp-get-connection-process vec) "scripts"
             (cons name (or scripts '())))))))

    (define (tramp-run-test vec switch localname)
      ;; GNU Emacs's `tramp-run-test' (`tramp-sh.el:4112').
      (tramp-send-command-and-check
       vec
       (format
        "%s %s %s"
        (tramp-get-test-command vec) switch
        (tramp-shell-quote-argument localname))))

    (define (tramp-find-executable vec progname dirlist . rest)
      ;; GNU Emacs's `tramp-find-executable' (`tramp-sh.el:4121').
      (let ((ignore-tilde (if (pair? rest) (car rest) #f))
            (ignore-path (if (and (pair? rest) (pair? (cdr rest)))
                             (cadr rest)
                             #f)))
        (unless ignore-path
          (set! dirlist (cons "$PATH" dirlist)))
        (when ignore-tilde
          ;; Remove all ~/foo directories from dirlist.
          (let loop ((dl dirlist) (newdl '()))
            (if (not (pair? dl))
                (set! dirlist (reverse newdl))
                (let ((d (car dl)))
                  (if (not (char-equal #\~ (string-ref d 0)))
                      (loop (cdr dl) (cons d newdl))
                      (loop (cdr dl) newdl))))))
        (let ((command
               (concat
                (if (pair? dirlist)
                    (format "PATH=%s " (string-join dirlist ":"))
                    "")
                "command -v " progname))
              (pipe-buf (tramp-get-remote-pipe-buf vec))
              (tmpfile #f) (chunk #f) (chunksize #f))
          (if (length< command pipe-buf)
              (tramp-send-command-and-check vec command)
              ;; Use a temporary file.  We cannot use `write-region'
              ;; because setting the remote path happens in the early
              ;; connection handshake, and not all external tools are
              ;; determined yet.
              (begin
                (set! command (concat command "\n"))
                (set! tmpfile (tramp-make-tramp-temp-file vec))
                (let loop ()
                  (unless (string-empty-p command)
                    (set! chunksize (min (string-length command)
                                         (quotient pipe-buf 2)))
                    (set! chunk (substring command 0 chunksize))
                    (set! command (substring command chunksize))
                    (tramp-send-command
                     vec (format "printf \"%%b\" \"$*\" %s >>%s"
                                 (tramp-shell-quote-argument chunk)
                                 (tramp-shell-quote-argument tmpfile)))
                    (loop)))
                (tramp-send-command-and-check
                 vec (format ". %s && rm -f %s" tmpfile tmpfile))))
          (string-trim
           (tramp-get-buffer-string (tramp-get-connection-buffer vec))))))

    (define (tramp-set-remote-path vec)
      ;; GNU Emacs's `tramp-set-remote-path' (`tramp-sh.el:4175').
      (let ((command
             (format
              "PATH=%s && export PATH"
              (string-join (tramp-get-remote-path vec) ":")))
            (pipe-buf (tramp-get-remote-pipe-buf vec))
            (tmpfile #f) (chunk #f) (chunksize #f))
        (tramp-message vec 5 "Setting $PATH environment variable")
        (if (length< command pipe-buf)
            (tramp-send-command vec command)
            ;; Use a temporary file.  We cannot use `write-region'
            ;; because setting the remote path happens in the early
            ;; connection handshake, and not all external tools are
            ;; determined yet.  Furthermore, we know that the COMMAND
            ;; is too long, due to a very long remote-path.  Set it
            ;; temporarily to something short.
            (let ((key (tramp-get-process vec)))
              (with-tramp-saved-connection-property key "remote-path"
                (tramp-set-connection-property
                 key "remote-path" '("/bin" "/usr/bin"))
                (set! command (concat command "\n"))
                (set! tmpfile (tramp-make-tramp-temp-file vec))
                (let loop ()
                  (unless (string-empty-p command)
                    (set! chunksize (min (string-length command)
                                         (quotient pipe-buf 2)))
                    (set! chunk (substring command 0 chunksize))
                    (set! command (substring command chunksize))
                    (tramp-send-command
                     vec (format "printf \"%%b\" \"$*\" %s >>%s"
                                 (tramp-shell-quote-argument chunk)
                                 (tramp-shell-quote-argument tmpfile)))
                    (loop)))
                (tramp-send-command
                 vec (format ". %s && rm -f %s" tmpfile tmpfile)))))))

    (define (tramp-find-file-exists-command vec)
      ;; GNU Emacs's `tramp-find-file-exists-command' (`tramp-sh.el:4214').
      (let ((existing "/")
            (nonexistent
             (tramp-shell-quote-argument "/ this file does not exist "))
            (result #f))
        (define (works? command)
          (and (tramp-send-command-and-check
                vec (format "%s %s" command existing))
               (not (tramp-send-command-and-check
                     vec (format "%s %s" command nonexistent)))))
        (unless
            (or
             (ignore-errors
               (set! result (format "%s -e" (tramp-get-test-command vec)))
               (works? result))
             (ignore-errors
               (set! result "/bin/test -e")
               (works? result))
             (ignore-errors
               (set! result "/usr/bin/test -e")
               (works? result))
             ;; We cannot use `tramp-get-ls-command', this results in an
             ;; infloop.  (Bug#65321)
             (ignore-errors
               (set! result
                     (format "ls -d >%s" (tramp-get-remote-null-device vec)))
               (works? result)))
          (tramp-error
           vec 'remote-file-error
           "Couldn't find command to check if file exists"))
        (tramp-set-file-property vec existing "file-exists-p" #t)
        result))


    (define (tramp-open-shell vec shell)
      ;; GNU Emacs's `tramp-open-shell' (`tramp-sh.el:4284').
      (with-tramp-progress-reporter
          vec 5 (format-message "Opening remote shell `%s'" shell)
        (tramp-send-command
         vec (format
              (concat
               "exec env TERM='%s' INSIDE_EMACS='%s' "
               "ENV=%s %s PROMPT_COMMAND='' PS1=%s PS2='' PS3='' "
               "QUOTING_STYLE=literal %s %s -i")
              (*tramp-terminal-type*) (tramp-inside-emacs)
              (or (getenv-internal "ENV" (*tramp-remote-process-environment*))
                  "")
              (if (string? (*tramp-histfile-override*))
                  (format "HISTFILE=%s"
                          (tramp-shell-quote-argument
                           (*tramp-histfile-override*)))
                  (if (*tramp-histfile-override*)
                      "HISTFILE='' HISTFILESIZE=0 HISTSIZE=0"
                      ""))
              (tramp-shell-quote-argument tramp-end-of-output)
              shell (or (tramp-get-sh-extra-args shell) ""))
         #t #t)

        ;; Sanity check.
        (tramp-barf-if-no-shell-prompt
         (tramp-get-connection-process vec) 60
         "Couldn't find remote shell prompt for %s" shell)
        (unless
            (tramp-check-for-regexp
             (tramp-get-connection-process vec)
             (rx (literal tramp-end-of-output)))
          (tramp-wait-for-output (tramp-get-connection-process vec))
          (tramp-message vec 5 "Setting shell prompt")
          (tramp-send-command
           vec (format "PS1=%s PS2='' PS3='' PROMPT_COMMAND=''"
                       (tramp-shell-quote-argument tramp-end-of-output))
           #t #t)
          (tramp-barf-if-no-shell-prompt
           (tramp-get-connection-process vec) 60
           "Couldn't find remote shell prompt for %s" shell))
        (tramp-wait-for-output (tramp-get-connection-process vec))

        ;; Check proper HISTFILE setting.  We give up when not working.
        (when (string? (*tramp-histfile-override*))
          (when (and (string-match-p "~" (*tramp-histfile-override*))
                     (not (tramp-send-command-and-check vec "(cd)")))
            (tramp-user-error
             vec "No home directory, change `tramp-histfile-override'"))
          (when (file-name-directory (*tramp-histfile-override*))
            (tramp-barf-unless-okay
             vec
             (format
              "(cd %s)"
              (tramp-shell-quote-argument
               (file-name-directory (*tramp-histfile-override*))))
             "`tramp-histfile-override' uses invalid file `%s'"
             (*tramp-histfile-override*))))

        (tramp-flush-connection-property
         (tramp-get-connection-process vec) "scripts")
        (tramp-set-connection-property
         (tramp-get-connection-process vec) "remote-shell" shell)))

    (define (tramp-find-shell vec)
      ;; GNU Emacs's `tramp-find-shell' (`tramp-sh.el:4371').
      ;; If we are in `make-process', we don't need another shell.
      (unless (tramp-get-connection-property vec " process-name")
        (with-current-buffer (tramp-get-buffer vec)
          (let ((default-shell
                 (tramp-get-method-parameter vec 'tramp-remote-shell))
                (shell #f))
            (set! shell
                  (with-tramp-connection-property vec "remote-shell"
                    ;; CCC: "root" does not exist always, see my QNAP
                    ;; TS-459.  Which check could we apply instead?
                    (tramp-send-command
                     vec (format "echo ~%s" tramp-root-id-string) #t)
                    (if (or (string-match-p
                             (rx bol "~" (literal tramp-root-id-string) eol)
                             (buffer-string))
                            ;; The default shell (ksh93) of OpenSolaris
                            ;; and Solaris is buggy.  We've got reports
                            ;; for "SunOS 5.10" and "SunOS 5.11" so far.
                            (tramp-check-remote-uname vec tramp-sunos-unames))
                        (or (tramp-find-executable
                             vec "bash" (tramp-get-remote-path vec) #t #t)
                            (tramp-find-executable
                             vec "ksh" (tramp-get-remote-path vec) #t #t)
                            ;; Maybe it works at least for some other commands.
                            (begin
                              (tramp-warning
                               vec
                               (concat
                                "Couldn't find a remote shell which groks tilde "
                                "expansion, using `%s'")
                               default-shell)
                              default-shell))
                        default-shell)))
            ;; Open a new shell if needed.
            (unless (string-equal shell default-shell)
              (tramp-message
               vec 5 "Starting remote shell `%s' for tilde expansion" shell)
              (tramp-open-shell vec shell))))))

    (define (tramp-barf-if-no-shell-prompt proc timeout . error-args)
      ;; GNU Emacs's `tramp-barf-if-no-shell-prompt' (`tramp-sh.el:4416').
      (let ((vec (process-get proc 'tramp-vector)))
        (condition-case err
            (tramp-wait-for-regexp
             proc timeout
             (rx
              (| (regexp (*shell-prompt-pattern*))
                 (regexp (*tramp-shell-prompt-pattern*)))
              (? (regexp ansi-color-control-seq-regexp))
              eos))
          (error
           (delete-process proc)
           (apply tramp-error-with-buffer
                  (tramp-get-connection-buffer vec) vec
                  'remote-file-error error-args)))))

    (define tramp-config-check #f
      ;; ^ GNU Emacs's `tramp-config-check' (`tramp-sh.el:4429').
      )

    (define (tramp-open-connection-setup-interactive-shell proc vec)
      ;; GNU Emacs's `tramp-open-connection-setup-interactive-shell'
      ;; (`tramp-sh.el:4442').
      (parameterize ((*case-fold-search* #t))
        (tramp-open-shell
         vec (tramp-get-method-parameter vec 'tramp-remote-shell))
        (tramp-message vec 5 "Setting up remote shell environment")

        ;; Disable line editing.  Dump option settings in the traces.
        (tramp-send-command
         vec
         (if (>= (*tramp-verbose*) 9) "set +o vi +o emacs -o"
             "set +o vi +o emacs")
         #t)

        ;; Disable echo expansion.
        (tramp-send-command
         vec "stty -inlcr -onlcr -echo kill '^U' erase '^H'" #t)
        ;; Check whether the echo has really been disabled.  Some
        ;; implementations, like busybox of embedded GNU/Linux, don't
        ;; support disabling.
        (tramp-send-command vec "echo foo" #t)
        (with-current-buffer (process-buffer proc)
          (goto-char (point-min))
          (when (looking-at-p "echo foo")
            (tramp-set-connection-property proc "remote-echo" #t)
            (tramp-message vec 5 "Remote echo still on. Ok.")
            ;; Make sure backspaces and their echo are enabled and no line
            ;; width magic interferes with them.
            (tramp-send-command vec "stty icanon erase ^H cols 32767" #t)))

        ;; Check whether the output of "uname -sr" has been changed.  If
        ;; yes, this is a strong indication that we must expire all
        ;; connection properties.  We start again with
        ;; `tramp-maybe-open-connection', it will be caught there.  The
        ;; same check will be applied with the function kept in
        ;; `tramp-config-check'.
        (tramp-message vec 5 "Checking system information")
        (let* ((old-uname (tramp-get-connection-property vec "uname"))
               (uname
                ;; If we are in `make-process', we don't need to recompute.
                (if (and old-uname
                         (tramp-get-connection-property vec " process-name"))
                    old-uname
                    (tramp-set-connection-property
                     vec "uname"
                     (tramp-send-command-and-read
                      vec "echo \\\"`uname -sr`\\\""))))
               (config-check-function
                (buffer-local-value 'tramp-config-check (process-buffer proc)))
               (old-config-check
                (and config-check-function
                     (tramp-get-connection-property vec "config-check-data")))
               (config-check
                (and config-check-function
                     ;; If we are in `make-process', we don't need to
                     ;; recompute.
                     (if (and old-config-check
                              (tramp-get-connection-property
                               vec " process-name"))
                         old-config-check
                         (tramp-set-connection-property
                          vec "config-check-data"
                          (tramp-compat-funcall config-check-function vec))))))
          (when (and (string? old-uname) (string? uname)
                     (not (string-equal old-uname uname)))
            (tramp-message
             vec 3
             "Connection reset, because remote host changed from `%s' to `%s'"
             old-uname uname)
            ;; We want to keep the password.
            ((*tramp-cleanup-connection-function*) vec 'keep-debug #t #t)
            (throw 'uname-changed (tramp-maybe-open-connection vec)))
          (when (and (string? old-config-check) (string? config-check)
                     (not (string-equal old-config-check config-check)))
            (tramp-message
             vec 3
             "Connection reset, because remote configuration changed from `%s' to `%s'"
             old-config-check config-check)
            ;; We want to keep the password.
            ((*tramp-cleanup-connection-function*) vec 'keep-debug #t #t)
            (throw 'uname-changed (tramp-maybe-open-connection vec)))

          ;; Dump /etc/os-release in the traces.
          (when (>= (*tramp-verbose*) 9)
            (tramp-send-command
             vec (format "cat /etc/os-release 2>%s"
                         (tramp-get-remote-null-device vec))
             #t))

          ;; Try to set up the coding system correctly.
          ;; CCC this can't be the right way to do it.  Hm.
          (tramp-message vec 5 "Determining coding system")
          (with-current-buffer (process-buffer proc)
            ;; Use MULE to select the right EOL convention for communicating
            ;; with the process.
            (let ((cs (or (and (memq 'utf-8-hfs (coding-system-list))
                               (string-prefix-p "Darwin" uname)
                               ;; Starting from macOS High Sierra the default
                               ;; file system is APFS (see
                               ;; https://developer.apple.com/documentation/foundation/about-apple-file-system),
                               ;; and it is a non-normalizing file system.
                               (let ((ver (string-trim
                                           (string-remove-prefix "Darwin" uname))))
                                 (condition-case nil
                                     (version< ver "17")
                                   (error #t)))
                               (cons 'utf-8-hfs 'utf-8-hfs))
                          (and (memq 'utf-8 (coding-system-list))
                               (string-match-p
                                (rx "utf" (? "-") "8")
                                (tramp-get-remote-locale vec))
                               (cons 'utf-8 'utf-8))
                          (process-coding-system proc)
                          (cons 'undecided 'undecided)))
                  (cs-decode #f) (cs-encode #f))
              (when (symbolp cs) (set! cs (cons cs cs)))
              (set! cs-decode (or (car cs) 'undecided))
              (set! cs-encode (or (cdr cs) 'undecided))
              (set! cs-encode
                    (coding-system-change-eol-conversion
                     cs-encode (if (string-prefix-p "Darwin" uname) 'mac 'unix)))
              (tramp-send-command vec "(echo foo ; echo bar)" #t)
              (goto-char (point-min))
              (when (search-forward "\r" #f #t)
                (set! cs-decode
                      (coding-system-change-eol-conversion cs-decode 'dos)))
              (set-process-coding-system proc cs-decode cs-encode)
              (tramp-message
               vec 5 "Setting coding system to `%s' and `%s'"
               cs-decode cs-encode)))

          ;; Check whether the remote host suffers from buggy
          ;; `send-process-string'.  This is known for FreeBSD (see comment
          ;; in `send_process', file process.c).  I've tested sending 624
          ;; bytes successfully, sending 625 bytes failed.  Emacs makes a
          ;; hack when this host type is detected locally.  It cannot handle
          ;; remote hosts, though.
          (with-tramp-connection-property proc "chunksize"
            (cond
             ((and (integer? (*tramp-chunksize*)) (> (*tramp-chunksize*) 0))
              (*tramp-chunksize*))
             (else
              (tramp-message
               vec 5 "Checking remote host type for `send-process-string' bug")
              (if (string-match-p (rx (| "FreeBSD" "DragonFly")) uname)
                  500 0))))

          ;; Set remote PATH variable.
          (tramp-set-remote-path vec)

          ;; Search for a good shell before searching for a command which
          ;; checks if a file exists.  This is done because Tramp wants to
          ;; use "test foo; echo $?" to check if various conditions hold,
          ;; and there are buggy /bin/sh implementations which don't execute
          ;; the "echo $?"  part if the "test" part has an error.  In
          ;; particular, the OpenSolaris /bin/sh is a problem.  There are
          ;; also other problems with /bin/sh of OpenSolaris, like
          ;; redirection of stderr in function declarations, or changing
          ;; HISTFILE in place.  Therefore, OpenSolaris' /bin/sh is replaced
          ;; by bash, when detected.
          (tramp-find-shell vec)

          ;; Disable unexpected output.
          (tramp-send-command
           vec
           (format "mesg n 2>%s; biff n 2>%s"
                   (tramp-get-remote-null-device vec)
                   (tramp-get-remote-null-device vec))
           #t)

          ;; IRIX64 bash expands "!" even when in single quotes.  This
          ;; destroys our shell functions, we must disable it.
          (when (string-prefix-p "IRIX64" uname)
            (tramp-send-command vec "set +H" #t))

          ;; Disable tab expansion.
          (if (string-match-p tramp-bsd-unames uname)
              (tramp-send-command vec "stty tabs" #t)
              (tramp-send-command vec "stty tab0" #t))

          ;; Set utf8 encoding.  Needed for macOS, for example.  This is
          ;; non-POSIX, so we must expect errors on some systems.
          (tramp-send-command
           vec (concat "stty iutf8 2>" (tramp-get-remote-null-device vec)) #t)

          ;; Set `remote-tty' process property.
          (let ((tty (tramp-send-command-and-read
                      vec "echo \\\"`tty`\\\"" 'noerror)))
            (unless (tramp-string-empty-or-nil-p tty)
              (process-put proc 'remote-tty tty)
              (tramp-set-connection-property proc "remote-tty" tty)))

          ;; Dump stty settings in the traces.
          (when (>= (*tramp-verbose*) 9)
            (tramp-send-command vec "stty -a" #t))

          ;; Set the environment.
          (tramp-message vec 5 "Setting default environment")

          (let ((unset '()) (vars '()))
            (for-each
             (lambda (item)
               (set! item (string-split item "="))
               (set-cdr! item (string-join (cdr item) "="))
               (if (and (string? (cdr item))
                        (not (string-empty-p (cdr item))))
                   (set! vars
                         (cons (format "%s %s" (car item) (cdr item)) vars))
                   (set! unset (cons (car item) unset))))
             (reverse
              (append (list (tramp-get-remote-locale vec))
                      (copy-sequence (*tramp-remote-process-environment*)))))
            (when (pair? vars)
              (tramp-send-command
               vec
               (format
                "while read var val; do export $var=\"$val\"; done <<'%s'\n%s\n%s"
                tramp-end-of-heredoc
                (string-join vars "\n")
                tramp-end-of-heredoc)
               #t))
            (when (pair? unset)
              (tramp-send-command
               vec (format "unset %s" (string-join unset " ")) #t))))))


    (define (tramp-find-inline-encoding vec)
      ;; GNU Emacs's `tramp-find-inline-encoding' (`tramp-sh.el:4750').
      (save-excursion
        (let ((local-commands tramp-local-coding-commands)
              (magic "xyzzy")
              (p (tramp-get-connection-process vec))
              (loc-enc #f) (loc-dec #f) (rem-enc #f) (rem-dec #f)
              (rem-test #f) (litem #f) (ritem #f) (found #f))
          (let loop ()
            (when (and (pair? local-commands) (not found))
              (set! litem (car local-commands))
              (set! local-commands (cdr local-commands))
              (catch 'wont-work-local
                (lambda ()
                  (let ((format (nth 0 litem))
                        (remote-commands tramp-remote-coding-commands))
                    (set! loc-enc (nth 1 litem))
                    (set! loc-dec (nth 2 litem))
                    ;; If the local encoder or decoder is a string, the
                    ;; corresponding command has to work locally.
                    (if (not (string? loc-enc))
                        (tramp-message
                         vec 5 "Checking local encoding function `%s'" loc-enc)
                        (begin
                          (tramp-message
                           vec 5
                           "Checking local encoding command `%s' for sanity"
                           loc-enc)
                          (set! loc-enc (tramp-expand-script #f loc-enc))
                          (unless (string? loc-enc)
                            (throw 'wont-work-local #f))
                          (unless (zerop
                                   (tramp-call-local-coding-command
                                    loc-enc #f #f))
                            (throw 'wont-work-local #f))))
                    (if (not (string? loc-dec))
                        (tramp-message
                         vec 5 "Checking local decoding function `%s'" loc-dec)
                        (begin
                          (tramp-message
                           vec 5
                           "Checking local decoding command `%s' for sanity"
                           loc-dec)
                          (set! loc-dec (tramp-expand-script #f loc-dec))
                          (unless (string? loc-dec)
                            (throw 'wont-work-local #f))
                          (unless (zerop
                                   (tramp-call-local-coding-command
                                    loc-dec #f #f))
                            (throw 'wont-work-local #f))))
                    ;; Search for remote coding commands with the same format
                    (let rloop ()
                      (when (and (pair? remote-commands) (not found))
                        (set! ritem (car remote-commands))
                        (set! remote-commands (cdr remote-commands))
                        (catch 'wont-work-remote
                          (lambda ()
                            (when (equal? format (nth 0 ritem))
                              (set! rem-enc (nth 1 ritem))
                              (set! rem-dec (nth 2 ritem))
                              (set! rem-test (nth 3 ritem))
                              ;; Check the remote test command if exists.
                              (when (string? rem-test)
                                (tramp-message
                                 vec 5 "Checking remote test command `%s'"
                                 rem-test)
                                (unless (tramp-send-command-and-check
                                         vec rem-test #t)
                                  (throw 'wont-work-remote #f)))
                              ;; Check if remote encoding and decoding commands
                              ;; can be called remotely with null input and
                              ;; output.
                              (unless (string? rem-enc)
                                (let ((name (symbol-name rem-enc))
                                      (value (%tramp-sh-script-value rem-enc)))
                                  (set! name (string-replace "-" "_" name))
                                  (unless (tramp-expand-script vec value)
                                    (throw 'wont-work-remote #f))
                                  (tramp-maybe-send-script vec value name)
                                  (set! rem-enc name)))
                              (tramp-message
                               vec 5
                               "Checking remote encoding command `%s' for sanity"
                               rem-enc)
                              (unless (tramp-send-command-and-check
                                       vec
                                       (format "%s <%s" rem-enc
                                               (tramp-get-remote-null-device vec))
                                       #t)
                                (throw 'wont-work-remote #f))

                              (unless (string? rem-dec)
                                (let ((name (symbol-name rem-dec))
                                      (value (%tramp-sh-script-value rem-dec)))
                                  (set! name (string-replace "-" "_" name))
                                  (unless (tramp-expand-script vec value)
                                    (throw 'wont-work-remote #f))
                                  (tramp-maybe-send-script vec value name)
                                  (set! rem-dec name)))
                              (tramp-message
                               vec 5
                               "Checking remote decoding command `%s' for sanity"
                               rem-dec)
                              (unless (tramp-send-command-and-check
                                       vec
                                       (format "echo %s | %s | %s"
                                               magic rem-enc rem-dec)
                                       #t)
                                (throw 'wont-work-remote #f))

                              (with-current-buffer (tramp-get-connection-buffer vec)
                                (goto-char (point-min))
                                (unless (looking-at-p (rx (literal magic)))
                                  (throw 'wont-work-remote #f)))

                              ;; `rem-enc' and `rem-dec' could be a string
                              ;; meanwhile.
                              (set! rem-enc (nth 1 ritem))
                              (set! rem-dec (nth 2 ritem))
                              (set! found #t)))
                          (lambda (k . vals) #f))
                        (rloop))))
                  )
                (lambda (k . vals) #f))
              (loop)))

          (if found
              (begin
                ;; Set connection properties.  Since the commands are risky
                ;; (due to output direction), we cache them in the process
                ;; cache.
                (tramp-message vec 5 "Using local encoding `%s'" loc-enc)
                (tramp-set-connection-property p "local-encoding" loc-enc)
                (tramp-message vec 5 "Using local decoding `%s'" loc-dec)
                (tramp-set-connection-property p "local-decoding" loc-dec)
                (tramp-message vec 5 "Using remote encoding `%s'" rem-enc)
                (tramp-set-connection-property p "remote-encoding" rem-enc)
                (tramp-message vec 5 "Using remote decoding `%s'" rem-dec)
                (tramp-set-connection-property p "remote-decoding" rem-dec))
              #f))))

    (define (tramp-call-local-coding-command cmd input output)
      ;; GNU Emacs's `tramp-call-local-coding-command' (`tramp-sh.el:4867').
      (tramp-call-process
       #f (*tramp-encoding-shell*)
       (if (and input (not (string-search "%s" cmd))) input #f)
       (if (eq? output #t) #t #f)
       #f
       (*tramp-encoding-command-switch*)
       (concat
        (if (string-search "%s" cmd) (format cmd input) cmd)
        (if (string? output) (concat " >" output) ""))))

    (define (tramp-find-inline-compress vec)
      ;; GNU Emacs's `tramp-find-inline-compress' (`tramp-sh.el:4899').
      (save-excursion
        (let ((commands tramp-inline-compress-commands)
              (magic "xyzzy")
              (p (tramp-get-connection-process vec))
              (item #f) (compress #f) (decompress #f) (found #f))
          (let loop ()
            (when (and (pair? commands) (not found))
              (catch 'next
                (lambda ()
                  (set! item (car commands))
                  (set! commands (cdr commands))
                  (set! compress (nth 0 item))
                  (set! decompress (nth 1 item))
                  (tramp-message
                   vec 5
                   "Checking local compress commands `%s', `%s' for sanity"
                   compress decompress)
                  (with-temp-buffer
                    (unless (zerop
                             (tramp-call-local-coding-command
                              (format
                               "echo %s | %s | %s" magic
                               ;; Windows shells need the program file name
                               ;; after the pipe symbol be quoted if they use
                               ;; forward slashes as directory separators.
                               (mapconcat
                                tramp-unquote-shell-quote-argument
                                (string-split compress) " ")
                               (mapconcat
                                tramp-unquote-shell-quote-argument
                                (string-split decompress) " "))
                              #f #t))
                      (throw 'next #f))
                    (goto-char (point-min))
                    (unless (looking-at-p (rx (literal magic)))
                      (throw 'next #f)))
                  (tramp-message
                   vec 5
                   "Checking remote compress commands `%s', `%s' for sanity"
                   compress decompress)
                  (unless (tramp-send-command-and-check
                           vec
                           (format "echo %s | %s | %s" magic compress decompress)
                           #t)
                    (throw 'next #f))
                  (with-current-buffer (tramp-get-buffer vec)
                    (goto-char (point-min))
                    (unless (looking-at-p (rx (literal magic)))
                      (throw 'next #f)))
                  (set! found #t))
                (lambda (k . vals) #f))
              (loop)))

          ;; Did we find something?
          (if found
              (begin
                ;; Set connection properties.  Since the commands are
                ;; risky (due to output direction), we cache them in the
                ;; process cache.
                (tramp-message
                 vec 5 "Using inline transfer compress command `%s'" compress)
                (tramp-set-connection-property p "inline-compress" compress)
                (tramp-message
                 vec 5 "Using inline transfer decompress command `%s'"
                 decompress)
                (tramp-set-connection-property p "inline-decompress" decompress))
              (begin
                (tramp-set-connection-property p "inline-compress" #f)
                (tramp-set-connection-property p "inline-decompress" #f)
                (tramp-warning
                 vec "Couldn't find an inline transfer compress command"))))))

    (define (tramp-scp-direct-remote-copying vec1 vec2)
      ;; GNU Emacs's `tramp-scp-direct-remote-copying' (`tramp-sh.el:5122').
      (cond
       ((or (not (*tramp-use-scp-direct-remote-copying*)) (not vec1) (not vec2)
            (not (tramp-get-process vec1))
            (not (equal? (tramp-file-name-port vec1)
                         (tramp-file-name-port vec2)))
            (not (%assoc "%z" (tramp-get-method-parameter
                               vec1 'tramp-copy-args)))
            (not (%assoc "%z" (tramp-get-method-parameter
                               vec2 'tramp-copy-args))))
        "")
       ((parameterize ((*case-fold-search* #t))
          (and
           ;; Check, whether "scp" supports "-R" option.
           (with-tramp-connection-property #f "scp-R"
             (if (executable-find "scp")
                 (with-temp-buffer
                   (tramp-call-process vec1 "scp" #f #t #f "-R")
                   (goto-char (point-min))
                   (not (search-forward-regexp
                         (rx (| "illegal" "unknown") " option -- R") #f #t)))
                 #f))
           ;; Check, that RemoteCommand is not used.
           (with-tramp-connection-property
               (tramp-get-process vec1) "ssh-remote-command"
             (let ((command (list "ssh" "-G"
                                  (tramp-file-name-host vec1))))
               (with-temp-buffer
                 (tramp-call-process
                  vec1 (*tramp-encoding-shell*) #f #t #f
                  (*tramp-encoding-command-switch*)
                  (string-join command " "))
                 (goto-char (point-min))
                 (not (search-forward "remotecommand" #f #t)))))
           ;; Check hostkeys.
           (with-tramp-connection-property
               (tramp-get-process vec1)
               (concat "direct-remote-copying-"
                       (tramp-make-tramp-file-name vec2 'noloc))
             (let ((command
                    (append
                     (list "ssh" "-G" (tramp-file-name-host vec2) "|"
                           "grep" "-i" "^hostname" "|" "cut" "-d\" \"" "-f2" "|"
                           "ssh-keyscan" "-f" "-")
                     (if (tramp-file-name-port vec2)
                         (list "-p" (tramp-file-name-port vec2))
                         '())))
                   (found #f) (string #f))
               (with-temp-buffer
                 ;; Check hostkey of VEC2, seen from VEC1.
                 (tramp-send-command vec1 (string-join command " "))
                 ;; Check hostkey of VEC2, seen locally.
                 (tramp-call-process
                  vec1 (*tramp-encoding-shell*) #f #t #f
                  (*tramp-encoding-command-switch*)
                  (string-join command " "))
                 (goto-char (point-min))
                 (let loop ()
                   (unless (or found (eobp))
                     (set! string
                           (buffer-substring
                            (line-beginning-position) (line-end-position)))
                     (set! string
                           (and
                            (string-match
                             (rx bol (+ (not (any blank "#"))) blank
                                 (+ (not blank)) blank
                                 (group (+ (not blank))) eol)
                             string)
                            (match-string 1 string)))
                     (set! found
                           (and string
                                (with-current-buffer (tramp-get-buffer vec1)
                                  (goto-char (point-min))
                                  (search-forward string #f #t))))
                     (unless found
                       (forward-line)
                       (loop))))
                 found)))))
         "-R")
       (else "-3")))

    (define (tramp-timeout-session vec)
      ;; GNU Emacs's `tramp-timeout-session' (`tramp-sh.el:5200').
      (cond
       ;; Tramp is locked.  Try it, again.
       ((and (tramp-get-connection-property
              (tramp-get-connection-process vec) "locked")
             (let ((conn (tramp-current-connection)))
               (and (pair? conn) (tramp-file-name-equal-p vec (car conn)))))
        (tramp-message
         vec 5 "Cannot timeout session, trying it again in %s seconds." 5)
        (run-at-time 5 #f tramp-timeout-session vec))
       ;; There's a modified buffer.  Try it, again.
       ((seq-some
         (lambda (buf)
           (and (or (buffer-modified-p buf)
                    (with-current-buffer buf
                      ;; We don't know whether autorevert.el has been
                      ;; loaded already.
                      (tramp-compat-funcall auto-revert-active-p)))
                (let ((bfn (buffer-file-name buf)))
                  (and bfn
                       (let ((v (tramp-ensure-dissected-file-name bfn)))
                         (and v (tramp-file-name-equal-p vec v)))))))
         (or ((*tramp-list-remote-buffers-function*)) '()))
        (tramp-message
         vec 5
         (concat
          "Cannot timeout session (modified buffer), "
          "trying it again in %s seconds.")
         (tramp-get-method-parameter vec 'tramp-session-timeout))
        (run-at-time
         (tramp-get-method-parameter vec 'tramp-session-timeout) #f
         tramp-timeout-session vec))
       ;; Do it.
       (else
        (tramp-message
         vec 3 "Timeout session %s"
         (tramp-make-tramp-file-name vec 'noloc))
        ((*tramp-cleanup-connection-function*)
         vec 'keep-debug #f 'keep-processes))))


    (define (tramp-maybe-open-connection vec)
      ;; GNU Emacs's `tramp-maybe-open-connection' (`tramp-sh.el:5238').
      ;; During completion, don't reopen a new connection.
      ;; Same for slide-in timer or process-{filter,sentinel}.
      (unless (tramp-connectable-p vec)
        (throw 'non-essential 'non-essential))

      (with-tramp-debug-message vec "Opening connection"
        (parameterize ((*process-environment*
                        (copy-sequence (*process-environment*))))
          (let ((p (tramp-get-connection-process vec))
                (process-name
                 (tramp-get-connection-property vec " process-name"))
                (pos (with-current-buffer (tramp-get-connection-buffer vec)
                       (point))))

            ;; If Tramp opens the same connection within a short time
            ;; frame, there is a problem.  We shall signal this.
            (unless (or (process-live-p p)
                        (and (processp p) (not (*non-essential*)))
                        (not (let ((conn (tramp-current-connection)))
                               (and (pair? conn)
                                    (tramp-file-name-equal-p vec (car conn)))))
                        (time-less-p
                         (time-since (let ((conn (tramp-current-connection)))
                                       (and (pair? conn) (cdr conn))))
                         (or (*tramp-connection-min-time-diff*) 0)))
              (throw 'suppress 'suppress))

            ;; If too much time has passed since last command was sent,
            ;; look whether process is still alive.  If it isn't, kill it.
            ;; When using ssh, it can sometimes happen that the remote end
            ;; has hung up but the local ssh client doesn't recognize this
            ;; until it tries to send some data to the remote end.  So that's
            ;; why we try to send a command from time to time, then look
            ;; again whether the process is really alive.
            (condition-case nil
                (when (and (time-less-p
                            60 (time-since
                                (tramp-get-connection-property
                                 p "last-cmd-time" 0)))
                           (process-live-p p))
                  (tramp-send-command vec "echo are you awake" #t #t)
                  (unless (and (process-live-p p)
                               (tramp-wait-for-output p 10))
                    ;; The error will be caught locally.
                    (tramp-error vec 'remote-file-error "Awake did fail")))
              (remote-file-error
               ((*tramp-cleanup-connection-function*) vec #t)
               (set! p #f)))

            ;; New connection must be opened.
            (condition-case err
                (unless (process-live-p p)
                  (catch 'uname-changed
                    (lambda ()
                      ;; Start new process.
                      (when (and p (processp p))
                        (delete-process p))
                      (setenv "LC_ALL" (tramp-get-local-locale vec))
                      (if (string? (*tramp-histfile-override*))
                          (setenv "HISTFILE" (*tramp-histfile-override*))
                          (if (*tramp-histfile-override*)
                              (begin
                                (setenv "HISTFILE" #f)
                                (setenv "HISTFILESIZE" "0")
                                (setenv "HISTSIZE" "0"))))
                      (unless (string? (*tramp-encoding-shell*))
                        (tramp-error
                         vec 'remote-file-error
                         "`tramp-encoding-shell' not set"))
                      ;; `process-adaptive-read-buffering' and
                      ;; `process-coding-system-alist' have no counterpart
                      ;; in this tree; they were let-bound to nil in Emacs.
                      (parameterize
                          ((*process-connection-type*
                            (*tramp-process-connection-type*))
                           (*coding-system-for-read* #f))
                        (let* ((current-host tramp-system-name)
                               (target-alist (tramp-compute-multi-hops vec))
                               (previous-hop tramp-null-hop)
                               ;; We will apply `tramp-ssh-or-plink-options'
                               ;; only for the first hop.
                               (options (tramp-ssh-or-plink-options vec))
                               (extra-args
                                (tramp-get-sh-extra-args
                                 (*tramp-encoding-shell*)))
                               ;; This must be done in order to avoid our file
                               ;; name handler.
                               (p (apply
                                   tramp-start-process vec
                                   (tramp-get-connection-name vec)
                                   (tramp-get-connection-buffer vec)
                                   (append
                                    (list (*tramp-encoding-shell*))
                                    (if extra-args
                                        (string-split extra-args)
                                        '())
                                    (if (*tramp-encoding-command-interactive*)
                                        (list (*tramp-encoding-command-interactive*))
                                        '())))))

                          ;; Set sentinel.  Initialize variables.
                          (set-process-sentinel p tramp-process-sentinel)
                          (set!tramp-current-connection
                           (cons vec (current-time)))

                          ;; Set connection-local variables.
                          (tramp-set-connection-local-variables vec)

                          ;; Check whether process is alive.
                          (tramp-barf-if-no-shell-prompt
                           p 10
                           "Couldn't find local shell prompt for %s"
                           (*tramp-encoding-shell*))

                          ;; Now do all the connections as specified.
                          (let hoploop ()
                            (when (pair? target-alist)
                              (let* ((hop (car target-alist))
                                     (l-method (tramp-file-name-method hop))
                                     (l-user (tramp-file-name-user hop))
                                     (l-domain (tramp-file-name-domain hop))
                                     (l-host (tramp-file-name-host hop))
                                     (l-port (tramp-file-name-port hop))
                                     (remote-shell
                                      (tramp-get-method-parameter
                                       hop 'tramp-remote-shell))
                                     (extra-args
                                      (tramp-get-sh-extra-args remote-shell))
                                     (async-args
                                      (flatten-tree
                                       (tramp-get-method-parameter
                                        hop 'tramp-async-args)))
                                     (connection-timeout
                                      (tramp-get-method-parameter
                                       hop 'tramp-connection-timeout
                                       (*tramp-connection-timeout*)))
                                     (command
                                      (tramp-expand-args
                                       hop 'tramp-login-program))
                                     ;; We don't create the temporary file.
                                     ;; In fact, it is just a prefix for the
                                     ;; ControlPath option of ssh; the real
                                     ;; temporary file has another name, and
                                     ;; it is created and protected by ssh.
                                     ;; It is also removed by ssh when the
                                     ;; connection is closed.  The temporary
                                     ;; file name is cached in the main
                                     ;; connection process, therefore we
                                     ;; cannot use `tramp-get-connection-process'.
                                     (tmpfile
                                      (with-tramp-connection-property
                                          (tramp-get-process vec) "temp-file"
                                        (tramp-compat-make-temp-name)))
                                     (quoted-user
                                      (if (not (tramp-string-empty-or-nil-p
                                                l-user))
                                          (if (equal? previous-hop
                                                      tramp-null-hop)
                                              (shell-quote-argument l-user)
                                              (tramp-shell-quote-argument
                                               l-user))
                                          #f))
                                     (r-shell #f))
                                ;; Check, whether there is a restricted shell.
                                (for-each
                                 (lambda (elt)
                                   (when (string-match-p elt current-host)
                                     (set! r-shell #t)))
                                 (*tramp-restricted-shell-hosts-alist*))
                                (set! current-host l-host)

                                ;; Set hop and password prompt vector.
                                (tramp-set-connection-property
                                 p "hop-vector" hop)
                                (tramp-set-connection-property
                                 p "pw-vector"
                                 (if (tramp-get-method-parameter
                                      hop 'tramp-password-previous-hop)
                                     (let ((pv (copy-tramp-file-name
                                                previous-hop)))
                                       (setf (tramp-file-name-method pv)
                                             l-method)
                                       pv)
                                     (make-tramp-file-name
                                      ':method l-method ':user l-user
                                      ':domain l-domain ':host l-host
                                      ':port l-port)))

                                ;; Set session timeout.
                                (when-let*
                                    ((timeout
                                      (tramp-get-method-parameter
                                       hop 'tramp-session-timeout)))
                                  (tramp-set-connection-property
                                   p "session-timeout" timeout))

                                ;; Replace `login-args' place holders.
                                (set!
                                 command
                                 (string-join
                                  (append
                                   ;; We do not want to see the trailing local
                                   ;; prompt in `start-file-process'.
                                   (if (not r-shell) '("exec") '())
                                   (list command)
                                   ;; Add arguments for asynchronous processes.
                                   (if process-name async-args '())
                                   (tramp-expand-args
                                    hop 'tramp-login-args #f
                                    #\h (or l-host "")
                                    #\u (or quoted-user "")
                                    #\p (or l-port "")
                                    #\c (format-spec options
                                                    (format-spec-make
                                                     #\t tmpfile))
                                    #\n (concat "2>" (tramp-get-remote-null-device
                                                    previous-hop))
                                    ;; This might be problematic.  We check
                                    ;; only for the first hop.  OTOH, checking
                                    ;; ssh options for every hop might be to
                                    ;; expensive.
                                    #\w (tramp-ssh-setenv-term vec)
                                    #\l (concat remote-shell " "
                                                extra-args " -i"))
                                   ;; A restricted shell does not allow "exec".
                                   (if r-shell '("&&" "exit") '())
                                   '("||" "exit"))
                                  " "))

                                ;; Send the command.
                                (with-tramp-progress-reporter
                                    vec 3
                                    (format
                                     "Opening connection%s for %s%s using %s"
                                     (if (tramp-string-empty-or-nil-p
                                          process-name)
                                         "" (concat " " process-name))
                                     (if (tramp-string-empty-or-nil-p l-user)
                                         "" (concat l-user "@"))
                                     (tramp-file-name-host-port hop)
                                     l-method)
                                  (tramp-send-command vec command #t #t)
                                  (tramp-process-actions
                                   p vec
                                   (min
                                    pos
                                    (with-current-buffer (process-buffer p)
                                      (point-max)))
                                   tramp-actions-before-shell
                                   connection-timeout))

                                ;; Next hop.
                                (tramp-flush-connection-property
                                 p "hop-vector")
                                (tramp-flush-connection-property
                                 p "pw-vector")
                                (set! options "")
                                (set! target-alist (cdr target-alist))
                                (set! previous-hop hop)
                                (hoploop))))

                          ;; Activate session timeout.
                          (when (tramp-get-connection-property
                                 p "session-timeout")
                            (run-at-time
                             (tramp-get-connection-property
                              p "session-timeout")
                             #f tramp-timeout-session vec))

                          ;; Make initial shell settings.
                          (with-tramp-progress-reporter
                              vec 3
                              (format
                               "Setup connection%s for %s%s using %s"
                               (if (tramp-string-empty-or-nil-p process-name)
                                   "" (concat " " process-name))
                               (if (tramp-string-empty-or-nil-p
                                    (tramp-file-name-user vec))
                                   ""
                                   (concat (tramp-file-name-user vec) "@"))
                               (tramp-file-name-host-port vec)
                               (tramp-file-name-method vec))
                            (tramp-open-connection-setup-interactive-shell
                             p vec))

                          ;; Mark it as connected.
                          (tramp-set-connection-property p "connected" #t))))
                    (lambda (key . vals) (and (pair? vals) (car vals)))))

              ;; Cleanup, and propagate the signal.
              (error
               ((*tramp-cleanup-connection-function*) vec #t)
               (signal (car err) (cdr err)))
              (quit
               ((*tramp-cleanup-connection-function*) vec #t)
               (signal (car err) (cdr err))))))))


    (define (tramp-method-out-of-band-p vec size)
      ;; GNU Emacs's `tramp-method-out-of-band-p' (`tramp-sh.el:5675').
      (and
       ;; It shall be an out-of-band method.
       (tramp-get-method-parameter vec 'tramp-copy-program)
       ;; There shouldn't be a multi-hop.
       (let ((hops (tramp-compute-multi-hops vec)))
         (or (not (pair? hops)) (null? (cdr hops))))
       ;; There must be a SIZE, otherwise the file doesn't exist.  A zero
       ;; SIZE is used for directories.
       (numberp size)
       ;; Either the file size is large enough, or (in rare cases) there
       ;; does not exist a remote encoding.
       (or (not (*tramp-copy-size-limit*))
           (> size (*tramp-copy-size-limit*))
           (not (tramp-get-inline-coding vec "remote-encoding" size)))))

    (define (%tramp-bundle-read-file-names vec files . rest)
      ;; GNU Emacs's `tramp-bundle-read-file-names' (`tramp-sh.el:3587').
      ;; The name is `%'-prefixed because Emacs has both the script
      ;; constant and this function under the same name (Lisp-2).
      (let ((expand (if (pair? rest) (car rest) #f)))
        (if files
            (begin
          (tramp-maybe-send-script
           vec tramp-bundle-read-file-names "tramp_bundle_read_file_names")
          (mapcar
           (lambda (elt)
             (tramp-set-file-property
              vec (car elt) "file-exists-p" (nth 1 elt))
             (tramp-set-file-property
              vec (car elt) "file-readable-p" (nth 2 elt))
             (tramp-set-file-property
              vec (car elt) "file-directory-p" (nth 3 elt))
             (tramp-set-file-property
              vec (car elt) "file-executable-p" (nth 4 elt))
             (car elt))
           (with-current-buffer (tramp-get-connection-buffer vec)
             ;; We cannot use `tramp-send-command-and-read', because this
             ;; does not cooperate well with heredoc documents.
             (unless (tramp-send-command-and-check
                      vec
                      (format
                       "tramp_bundle_read_file_names %s <<'%s'\n%s\n%s\n"
                       (if expand "expand" "")
                       tramp-end-of-heredoc
                       (mapconcat tramp-shell-quote-argument files "\n")
                       tramp-end-of-heredoc))
               (tramp-error
                vec 'remote-file-error "%s" (tramp-get-buffer-string)))
             ;; Read the expression.
             (goto-char (point-min))
             (tramp-sh--read-from-buffer)))
            #f))))

    (define (tramp-get-remote-path vec)
      ;; GNU Emacs's `tramp-get-remote-path' (`tramp-sh.el:5699').
      (with-current-buffer (tramp-get-connection-buffer vec)
        ;; Expand connection-local variables.
        (tramp-set-connection-local-variables vec)
        (with-tramp-connection-property (tramp-get-process vec) "remote-path"
          (let* ((remote-path (copy-tree (*tramp-remote-path*)))
                 (elt1 (memq 'tramp-default-remote-path remote-path))
                 (elt2 (memq 'tramp-own-remote-path remote-path))
                 (default-remote-path
                  (when elt1
                    (or
                     (with-tramp-connection-property
                         (tramp-get-process vec) "default-remote-path"
                       (tramp-send-command-and-read
                        vec
                        (format "echo \\\"`getconf PATH 2>%s`\\\""
                                (tramp-get-remote-null-device vec))
                        'noerror))
                     ;; Default if "getconf" is not available.
                     (begin
                       (tramp-message
                        vec 3
                        "`getconf PATH' not successful, using default value \"%s\"."
                        "/bin:/usr/bin")
                       "/bin:/usr/bin"))))
                 (own-remote-path
                  ;; The login shell could return more than just the $PATH
                  ;; string.  So we use `tramp-end-of-heredoc' as marker.
                  (when elt2
                    (or
                     (with-tramp-connection-property
                         (tramp-get-process vec) "own-remote-path"
                       (tramp-send-command-and-read
                        vec
                        (format
                         "%s %s %s 'echo %s \\\"$PATH\\\"'"
                         (tramp-get-method-parameter
                          vec 'tramp-remote-shell)
                         (string-join
                          (tramp-get-method-parameter
                           vec 'tramp-remote-shell-login)
                          " ")
                         (string-join
                          (tramp-get-method-parameter
                           vec 'tramp-remote-shell-args)
                          " ")
                         (tramp-shell-quote-argument tramp-end-of-heredoc))
                        'noerror
                        (rx (literal tramp-end-of-heredoc))))
                     (begin
                       (tramp-warning
                        vec "Could not retrieve `tramp-own-remote-path'")
                       #f)))))

            ;; Replace place holder `tramp-default-remote-path'.
            (when elt1
              (set-cdr! elt1
                        (append
                         (string-split (or default-remote-path "") ":" 'omit)
                         (cdr elt1)))
              (set! remote-path
                    (delq 'tramp-default-remote-path remote-path)))

            ;; Replace place holder `tramp-own-remote-path'.
            (when elt2
              (set-cdr! elt2
                        (append
                         (string-split (or own-remote-path "") ":" 'omit)
                         (cdr elt2)))
              (set! remote-path
                    (delq 'tramp-own-remote-path remote-path)))

            (parameterize
                ((*remote-file-name-inhibit-cache*
                  (tramp-suppress-remote-file-name-inhibit-cache)))
              ;; Remove double entries.
              (seq-uniq
               ;; Remove non-existing directories.
               (seq-remove
                (lambda (x)
                  (not (tramp-get-file-property vec x "file-directory-p")))
                ;; Remove trailing slashes.
                (mapcar
                 directory-file-name
                 (%tramp-bundle-read-file-names vec remote-path 'expand)))))))))

    (define (tramp-get-remote-arg-max vec)
      ;; GNU Emacs's `tramp-get-remote-arg-max' (`tramp-sh.el:5780').
      (with-tramp-connection-property vec "arg-max"
        (when-let*
            ((result
              (tramp-send-command-and-read
               vec
               (format "getconf ARG_MAX 2>%s"
                       (tramp-get-remote-null-device vec))
               'noerror))
             ((natnump result)))
          result)))

    (define (tramp-get-remote-pipe-buf vec)
      ;; GNU Emacs's `tramp-get-remote-pipe-buf' (`tramp-sh.el:5804').
      (with-tramp-connection-property vec "pipe-buf"
        (if-let*
            ((result
              (tramp-send-command-and-read
               vec
               (format "getconf PIPE_BUF / 2>%s"
                       (tramp-get-remote-null-device vec))
               'noerror))
             ((natnump result)))
            result
            4096)))

    (define (tramp-get-remote-locale vec)
      ;; GNU Emacs's `tramp-get-remote-locale' (`tramp-sh.el:5815').
      (with-tramp-connection-property vec "locale"
        (tramp-send-command vec "locale -a")
        (let ((candidates '("en_US.utf8" "C.utf8" "en_US.UTF-8" "C.UTF-8"))
              (locale #f))
          (with-current-buffer (tramp-get-connection-buffer vec)
            (let loop ()
              (when (pair? candidates)
                (goto-char (point-min))
                (if (string-match-p
                     (rx bol (literal (car candidates)) (? "\r") eol)
                     (buffer-string))
                    (begin
                      (set! locale (car candidates))
                      (set! candidates '()))
                    (set! candidates (cdr candidates)))
                (loop))))
          ;; Return value.
          (format "LC_ALL=%s" (or locale "C")))))

    (define (tramp-get-ls-command vec)
      ;; GNU Emacs's `tramp-get-ls-command' (`tramp-sh.el:5832').
      (with-tramp-connection-property vec "ls"
        (tramp-message vec 5 "Finding a suitable `ls' command")
        (or
         (catch 'ls-found
           (lambda ()
             (for-each
              (lambda (cmd)
                (let ((dl (tramp-get-remote-path vec))
                      (result #f))
                  (let loop ()
                    (if (and (pair? dl)
                             (begin
                               (set! result
                                     (tramp-find-executable
                                      vec cmd dl #t #t))
                               result))
                        ;; Check parameters.  On busybox, "ls" output
                        ;; coloring is enabled by default sometimes.  So we
                        ;; try to disable it when possible.  $LS_COLORING is
                        ;; not supported there.  Some "ls" versions are
                        ;; sensitive to the order of arguments, they fail
                        ;; when "-al" is after the "--color=never" argument.
                        (begin
                          (when (tramp-send-command-and-check
                                 vec (format "%s -lnd /" result))
                            (when (and (tramp-send-command-and-check
                                        vec (format
                                             "%s --color=never -al %s"
                                             result
                                             (tramp-get-remote-null-device vec)))
                                       (not (string-match-p
                                             "\x1b"
                                             (tramp-get-buffer-string
                                              (tramp-get-buffer vec)))))
                              (set! result (concat result " --color=never")))
                            (throw 'ls-found result))
                          (set! dl (cdr dl))
                          (loop))
                        #t))))
              (if (tramp-check-remote-uname vec tramp-bsd-unames)
                  '("gls" "ls" "gnuls")
                  '("gnuls" "ls" "gls")))
             #f)
           (lambda (key . vals) (and (pair? vals) (car vals))))
         (tramp-error
          vec 'remote-file-error "Couldn't find a proper `ls' command"))))

    (define (tramp-get-ls-command-with vec option)
      ;; GNU Emacs's `tramp-get-ls-command-with' (`tramp-sh.el:5868').
      (with-tramp-connection-property vec (concat "ls" option)
        (tramp-message vec 5 "Checking, whether `ls %s' works" option)
        ;; Some "ls" versions are sensitive to the order of arguments,
        ;; they fail when "-al" is after the "--dired" argument (for
        ;; example on FreeBSD).  Busybox does not support this kind of
        ;; options.
        (and
         (not
          (tramp-send-command-and-check
           vec
           (format "%s --help 2>&1 | grep -iq busybox"
                   (tramp-get-ls-command vec))))
         (tramp-send-command-and-check
          vec (format "%s %s -al %s"
                      (tramp-get-ls-command vec) option
                      (tramp-get-remote-null-device vec)))
         option)))

    (define (tramp-get-test-command vec)
      ;; GNU Emacs's `tramp-get-test-command' (`tramp-sh.el:5888').
      (with-tramp-connection-property vec "test"
        (tramp-message vec 5 "Finding a suitable `test' command")
        (if (tramp-send-command-and-check vec "test 0")
            "test"
            (tramp-find-executable vec "test" (tramp-get-remote-path vec)))))

    (define (tramp-get-test-nt-command vec)
      ;; GNU Emacs's `tramp-get-test-nt-command' (`tramp-sh.el:5896').
      ;; Does `test A -nt B' work?  Use abominable `find' construct if it
      ;; doesn't.  BSD/OS 4.0 wants the parentheses around the command,
      ;; for otherwise the shell crashes.
      (with-tramp-connection-property vec "test-nt"
        (or
         (begin
           (tramp-send-command
            vec (format "( %s / -nt / )" (tramp-get-test-command vec)))
           (with-current-buffer (tramp-get-buffer vec)
             (goto-char (point-min))
             (when (looking-at-p (rx (literal tramp-end-of-output)))
               (format "%s %%s -nt %%s" (tramp-get-test-command vec)))))
         (begin
           (tramp-send-command
            vec
            (format
             "tramp_test_nt () {\n%s -n \"`find $1 -prune -newer $2 -print`\"\n}"
             (tramp-get-test-command vec)))
           "tramp_test_nt %s %s"))))

    (define (tramp-get-file-exists-command vec)
      ;; GNU Emacs's `tramp-get-file-exists-command' (`tramp-sh.el:5918').
      (with-tramp-connection-property vec "file-exists"
        (tramp-message vec 5 "Finding command to check if file exists")
        (tramp-find-file-exists-command vec)))

    (define (tramp-get-remote-ln vec)
      ;; GNU Emacs's `tramp-get-remote-ln' (`tramp-sh.el:5924').
      (with-tramp-connection-property vec "ln"
        (tramp-message vec 5 "Finding a suitable `ln' command")
        (tramp-find-executable vec "ln" (tramp-get-remote-path vec))))

    (define (tramp-get-remote-perl vec)
      ;; GNU Emacs's `tramp-get-remote-perl' (`tramp-sh.el:5930').
      (with-tramp-connection-property vec "perl"
        (tramp-message vec 5 "Finding a suitable `perl' command")
        (let ((result
               (or (tramp-find-executable
                    vec "perl5" (tramp-get-remote-path vec))
                   (tramp-find-executable
                    vec "perl" (tramp-get-remote-path vec)))))
          ;; Perform a basic check.
          (and result
               (not (tramp-send-command-and-check
                     vec (format "%s -e 'print \"Hello\n\";'" result)))
               (set! result #f))
          ;; We must check also for some Perl modules.
          (when result
            (with-tramp-connection-property vec "perl-file-spec"
              (tramp-send-command-and-check
               vec (format "%s -e 'use File::Spec;'" result)))
            (with-tramp-connection-property vec "perl-cwd-realpath"
              (tramp-send-command-and-check
               vec (format "%s -e 'use Cwd \"realpath\";'" result))))
          result)))

    (define (tramp-get-remote-stat vec)
      ;; GNU Emacs's `tramp-get-remote-stat' (`tramp-sh.el:5952').
      (with-tramp-connection-property vec "stat"
        ;; stat on Solaris is buggy.  We've got reports for "SunOS 5.10"
        ;; and "SunOS 5.11" so far.
        (if (tramp-check-remote-uname vec tramp-sunos-unames)
            #f
            (begin
              (tramp-message vec 5 "Finding a suitable `stat' command")
              (let ((result (tramp-find-executable
                             vec "stat" (tramp-get-remote-path vec)))
                    (tmp #f))
                ;; Check whether stat(1) returns usable syntax.  "%s" does not
                ;; work on older AIX systems.  Recent GNU stat versions
                ;; (8.24?)  use shell quoted format for "%N", we check the
                ;; boundaries "`" and "'" and their localized variants,
                ;; therefore.  See Bug#23422 in coreutils.  Since GNU stat
                ;; 8.26, environment variable QUOTING_STYLE is supported.
                ;; We use "--format=" as indicator whether it is GNU stat.
                (when result
                  (set! tmp (tramp-send-command-and-read
                             vec
                             (format "%s --format='(\"%%N\" %%s)' /" result)
                             'noerror))
                  (unless (and (listp tmp) (string? (car tmp))
                               (string-equal (car tmp) "/")
                               (integer? (cadr tmp)))
                    (set! result #f)))
                result)))))

    (define (tramp-get-remote-readlink vec)
      ;; GNU Emacs's `tramp-get-remote-readlink' (`tramp-sh.el:5979').
      (with-tramp-connection-property vec "readlink"
        (tramp-message vec 5 "Finding a suitable `readlink' command")
        ;; See Bug#80075.
        (catch 'readlink-found
          (lambda ()
            (for-each
             (lambda (cmd)
               (when-let*
                   ((result (tramp-find-executable
                             vec cmd (tramp-get-remote-path vec)))
                    ((tramp-send-command-and-check
                      vec (format "%s --canonicalize-missing /" result))))
                 (throw 'readlink-found result)))
             '("gnureadlink" "readlink"))
            #f)
          (lambda (key . vals) (and (pair? vals) (car vals))))))

    (define (tramp-get-remote-touch vec)
      ;; GNU Emacs's `tramp-get-remote-touch' (`tramp-sh.el:5992').
      (with-tramp-connection-property vec "touch"
        (tramp-message vec 5 "Finding a suitable `touch' command")
        (when-let*
            ((result (tramp-find-executable
                      vec "touch" (tramp-get-remote-path vec)))
             (tmpfile (tramp-make-tramp-temp-name vec)))
          ;; Busyboxes do support the "-t" option only when they have
          ;; been built with the DESKTOP config option.  Let's check it.
          (tramp-set-connection-property
           vec "touch-t"
           (tramp-send-command-and-check
            vec
            (format
             "%s -t %s %s"
             result
             (format-time-string "%Y%m%d%H%M.%S")
             (tramp-file-local-name tmpfile))))
          ;; The touch command included in busybox (version 1.30.1-6) on
          ;; OpenWrt does not have the option "-h".
          (tramp-set-connection-property
           vec "touch-h"
           (tramp-send-command-and-check
            vec (format "%s -h %s" result (tramp-file-local-name tmpfile))))
          (delete-file tmpfile)
          result)))

    (define (tramp-get-remote-df vec)
      ;; GNU Emacs's `tramp-get-remote-df' (`tramp-sh.el:6019').
      (with-tramp-connection-property vec "df"
        (tramp-message vec 5 "Finding a suitable `df' command")
        (let ((df (tramp-find-executable
                   vec "df" (tramp-get-remote-path vec)))
              (result #f))
          (if df
              (cond
             ;; coreutils.
             ((tramp-send-command-and-check
               vec
               (format
                "%s /"
                (begin
                  (set! result
                        (format "%s --block-size=1 --output=size,used,avail"
                                df))
                  result)))
              (tramp-set-connection-property vec "df-blocksize" 1)
              result)
             ;; POSIX.1
             ((tramp-send-command-and-check
               vec
               (format "%s /" (begin (set! result (format "%s -k" df))
                                     result)))
              (tramp-set-connection-property vec "df-blocksize" 1024)
              result)
             (else #f))
              #f))))

    (define (tramp-get-remote-gio-monitor vec)
      ;; GNU Emacs's `tramp-get-remote-gio-monitor' (`tramp-sh.el:6042').
      (with-tramp-connection-property vec "gio-monitor"
        (tramp-message vec 5 "Finding a suitable `gio-monitor' command")
        (tramp-find-executable vec "gio" (tramp-get-remote-path vec) #t #t)))

    (define (tramp-get-remote-inotifywait vec)
      ;; GNU Emacs's `tramp-get-remote-inotifywait' (`tramp-sh.el:6048').
      (with-tramp-connection-property vec "inotifywait"
        (tramp-message vec 5 "Finding a suitable `inotifywait' command")
        (tramp-find-executable
         vec "inotifywait" (tramp-get-remote-path vec) #t #t)))

    (define (tramp-remote-inotifywait-with-P vec)
      ;; GNU Emacs's `tramp-remote-inotifywait-with-P' (`tramp-sh.el:6054').
      (with-tramp-connection-property vec "inotifywait-P"
        (tramp-message vec 5 "Checking, whether `inotifywait -P' works")
        (let ((result
               (tramp-send-command-and-read
                vec
                (format "echo \\\"`%s -P 2>&1`\\\""
                        (tramp-get-remote-inotifywait vec))
                'noerror)))
          (string-prefix-p "No files specified to watch!" result))))

    (define (tramp-get-remote-id vec)
      ;; GNU Emacs's `tramp-get-remote-id' (`tramp-sh.el:6066').
      (with-tramp-connection-property vec "id"
        (tramp-message vec 5 "Finding POSIX `id' command")
        (catch 'id-found
          (lambda ()
            (for-each
             (lambda (cmd)
               (let ((dl (tramp-get-remote-path vec)))
                 (let loop ()
                   (if (pair? dl)
                       (let ((result (tramp-find-executable
                                      vec cmd dl #t #t)))
                         (when result
                           ;; Check POSIX parameter.
                           (when (tramp-send-command-and-check
                                  vec (format "%s -u" result))
                             (throw 'id-found result)))
                         (set! dl (cdr dl))
                         (loop))
                       #t))))
             '("id" "gid"))
            #f)
          (lambda (key . vals) (and (pair? vals) (car vals))))))

    (define (tramp-get-remote-python vec)
      ;; GNU Emacs's `tramp-get-remote-python' (`tramp-sh.el:6080').
      (with-tramp-connection-property vec "python"
        (tramp-message vec 5 "Finding a suitable `python' command")
        (or (tramp-find-executable vec "python" (tramp-get-remote-path vec))
            (tramp-find-executable vec "python3" (tramp-get-remote-path vec)))))

    (define (tramp-get-remote-busybox vec)
      ;; GNU Emacs's `tramp-get-remote-busybox' (`tramp-sh.el:6087').
      (with-tramp-connection-property vec "busybox"
        (tramp-message vec 5 "Finding a suitable `busybox' command")
        (tramp-find-executable vec "busybox" (tramp-get-remote-path vec))))

    (define (tramp-get-remote-awk vec)
      ;; GNU Emacs's `tramp-get-remote-awk' (`tramp-sh.el:6093').
      (with-tramp-connection-property vec "awk"
        (tramp-message vec 5 "Finding a suitable `awk' command")
        (or (tramp-find-executable vec "awk" (tramp-get-remote-path vec))
            (when-let*
                ((busybox (tramp-get-remote-busybox vec))
                 (command (format "%s %s" busybox "awk"))
                 ((tramp-send-command-and-check
                   vec (concat command " {} <"
                               (tramp-get-remote-null-device vec)))))
              command))))

    (define (tramp-get-remote-hexdump vec)
      ;; GNU Emacs's `tramp-get-remote-hexdump' (`tramp-sh.el:6105').
      (with-tramp-connection-property vec "hexdump"
        (tramp-message vec 5 "Finding a suitable `hexdump' command")
        (or (tramp-find-executable vec "hexdump" (tramp-get-remote-path vec))
            (when-let*
                ((busybox (tramp-get-remote-busybox vec))
                 (command (format "%s %s" busybox "hexdump"))
                 ((tramp-send-command-and-check
                   vec (concat command " <"
                               (tramp-get-remote-null-device vec)))))
              command))))

    (define (tramp-get-remote-od vec)
      ;; GNU Emacs's `tramp-get-remote-od' (`tramp-sh.el:6117').
      (with-tramp-connection-property vec "od"
        (tramp-message vec 5 "Finding a suitable `od' command")
        (or (tramp-find-executable vec "od" (tramp-get-remote-path vec))
            (when-let*
                ((busybox (tramp-get-remote-busybox vec))
                 (command (format "%s %s" busybox "od"))
                 ((tramp-send-command-and-check
                   vec
                   (concat command " -A n <"
                           (tramp-get-remote-null-device vec)))))
              command))))

    (define (tramp-get-remote-chmod-h vec)
      ;; GNU Emacs's `tramp-get-remote-chmod-h' (`tramp-sh.el:6130').
      (with-tramp-connection-property vec "chmod-h"
        (tramp-message vec 5 "Finding a suitable `chmod' command with nofollow")
        (let ((tmpfile (tramp-make-tramp-temp-name vec)))
          (let ((result
                 (tramp-send-command-and-check
                  vec
                  (format
                   "ln -s foo %s && chmod -h %s 0777"
                   (tramp-file-local-name tmpfile)
                   (tramp-file-local-name tmpfile)))))
            (delete-file tmpfile)
            result))))

    (define (tramp-get-remote-mknod-or-mkfifo vec)
      ;; GNU Emacs's `tramp-get-remote-mknod-or-mkfifo' (`tramp-sh.el:6143').
      (with-tramp-connection-property vec "mknod-or-mkfifo"
        (tramp-message
         vec 5 "Finding a suitable `mknod' or `mkfifo' command")
        (let ((tmpfile (tramp-make-tramp-temp-name vec))
              (command #f)
              (result #f))
          (set! command "mknod %s p")
          (if (tramp-send-command-and-check
               vec (format command (tramp-file-local-name tmpfile)))
              (set! result command)
              (begin
                (set! command "mkfifo %s")
                (if (tramp-send-command-and-check
                     vec (format command (tramp-file-local-name tmpfile)))
                    (set! result command))))
          (delete-file tmpfile)
          result)))

    (define (tramp-get-remote-dev-tty vec)
      ;; GNU Emacs's `tramp-get-remote-dev-tty' (`tramp-sh.el:6160').
      (with-tramp-connection-property vec "dev-tty"
        (tramp-send-command-and-check vec "echo </dev/tty")))

    (define (tramp-get-inline-compress vec prop size)
      ;; GNU Emacs's `tramp-get-inline-compress' (`tramp-sh.el:6167').
      (if (and (integer? (*tramp-inline-compress-start-size*))
               (> size (*tramp-inline-compress-start-size*)))
          (with-tramp-connection-property (tramp-get-process vec) prop
            (tramp-find-inline-compress vec)
            (tramp-get-connection-property (tramp-get-process vec) prop))
          #f))

    (define (%tramp-sh-local-coding-procedure symbol)
      ;; Emacs `funcall`s the function symbol in `tramp-local-coding-commands'
      ;; through its obarray.  This tree has no function obarray, so the
      ;; procedure is resolved here.
      (cond
       ((eq? symbol 'base64-encode-region) base64-encode-region)
       ((eq? symbol 'base64-decode-region) base64-decode-region)
       ((eq? symbol 'tramp-uuencode-region) tramp-uuencode-region)
       ((eq? symbol 'uudecode-decode-region)
        (error "uudecode-decode-region is not ported"))
       (else (error "Unknown local coding function: ~a" symbol))))

    (define (tramp-get-inline-coding vec prop size)
      ;; GNU Emacs's `tramp-get-inline-coding' (`tramp-sh.el:6179').
      ;; We must catch the errors, because we want to return nil, when
      ;; no inline coding is found.
      (ignore-errors
        (let ((coding
               (with-tramp-connection-property (tramp-get-process vec) prop
                 (tramp-find-inline-encoding vec)
                 (tramp-get-connection-property (tramp-get-process vec) prop)))
              (prop1 (if (string-search "encoding" prop)
                         "inline-compress" "inline-decompress"))
              (compress #f))
          ;; The connection property might have been cached.  So we must
          ;; send the script to the remote side - maybe.
          (when (and coding (symbolp coding)
                     (string-search "remote" prop))
            (let ((name (symbol-name coding)))
              (set! name (string-replace "-" "_" name))
              (tramp-maybe-send-script
               vec (%tramp-sh-script-value coding) name)
              (set! coding name)))
          (if coding
              (begin
                ;; Check for the `compress' command.
                (set! compress (tramp-get-inline-compress vec prop1 size))
                ;; Return the value.
                (cond
             ((and compress (symbolp coding))
              (if (string-search "decompress" prop1)
                  (lambda (beg end)
                    ((%tramp-sh-local-coding-procedure coding) beg end)
                    (parameterize
                        ((*coding-system-for-write* 'binary)
                         (*coding-system-for-read* 'binary))
                      (let ((parts (string-split compress)))
                        (apply tramp-call-process-region
                               vec (point-min) (point-max)
                               (car parts) #t #t #f (cdr parts)))))
                  (lambda (beg end)
                    (parameterize
                        ((*coding-system-for-write* 'binary)
                         (*coding-system-for-read* 'binary))
                      (let ((parts (string-split compress)))
                        (apply tramp-call-process-region
                               vec beg end
                               (car parts) #t #t #f (cdr parts))))
                    ((%tramp-sh-local-coding-procedure coding)
                     (point-min) (point-max)))))
             ((symbolp coding)
              (%tramp-sh-local-coding-procedure coding))
             ((and compress (string-search "decoding" prop))
              (format
               ;; Windows shells need the program file name after
               ;; the pipe symbol be quoted if they use forward
               ;; slashes as directory separators.
               (cond
                ((and (string-search "local" prop)
                      (eq? system-type 'windows-nt))
                 "(%s | \"%s\")")
                ((string-search "local" prop) "(%s | %s)")
                (else "(%s | %s >%%s)"))
               coding compress))
             (compress
              (format
               ;; Windows shells need the program file name after
               ;; the pipe symbol be quoted if they use forward
               ;; slashes as directory separators.
               (if (and (string-search "local" prop)
                        (eq? system-type 'windows-nt))
                   "(%s <%%s | \"%s\")"
                   "(%s <%%s | %s)")
               compress coding))
             ((string-search "decoding" prop)
              (cond
               ((string-search "local" prop) (format "%s" coding))
               (else (format "%s >%%s" coding))))
             (else
              (format "%s <%%s" coding))))
              #f))))

    ;; Install the seams `tramp.scm' declared for the shell backend.
    (*tramp-get-remote-path-function* tramp-get-remote-path)
    (*tramp-get-remote-pipe-buf-function* tramp-get-remote-pipe-buf)
    (*tramp-ssh-or-plink-options-function* tramp-ssh-or-plink-options)
    (*tramp-send-command-function* tramp-send-command)
    (*tramp-send-command-and-check-function* tramp-send-command-and-check)


    ;;------------------------------------------------------------------
    ;; File Name Handler Functions (`tramp-sh.el:1344'-`.  First chunk:
    ;; basic attributes, modes/times, ids, SELinux, ACL and permissions.
    ;;------------------------------------------------------------------

    (define (tramp-sh-handle-make-symbolic-link
             target linkname . rest)
      ;; GNU Emacs's `tramp-sh-handle-make-symbolic-link'
      ;; (`tramp-sh.el:1344').
      (let ((ok-if-already-exists (if (pair? rest) (car rest) #f)))
        (let ((v (tramp-dissect-file-name (expand-file-name linkname))))
          (unless (tramp-get-remote-ln v)
            (tramp-error
             v 'file-error
             (concat "Making a symbolic link: "
                     "ln(1) does not exist on the remote host"))))
        (tramp-skeleton-make-symbolic-link
            target linkname ok-if-already-exists
          (tramp-send-command-and-check
           v (format
              "cd %s && %s -sf %s %s"
              (tramp-shell-quote-argument (file-name-directory localname))
              (tramp-get-remote-ln v)
              (tramp-shell-quote-argument target)
              ;; The command could exceed PATH_MAX, so we use relative
              ;; file names.
              (tramp-shell-quote-argument
               (concat "./" (file-name-nondirectory localname))))))))

    (define (tramp-sh-handle-file-truename filename)
      ;; GNU Emacs's `tramp-sh-handle-file-truename' (`tramp-sh.el:1366').
      (tramp-skeleton-file-truename filename
        (cond
         ;; Use GNU readlink --canonicalize-missing where available.
         ((tramp-get-remote-readlink v)
          (tramp-maybe-send-script
           v tramp-readlink-file-truename "tramp_readlink_file_truename")
          (tramp-send-command-and-check
           v (format "tramp_readlink_file_truename %s"
                     (tramp-shell-quote-argument localname)))
          (with-current-buffer (tramp-get-connection-buffer v)
            (goto-char (point-min))
            (tramp-set-file-property
             v localname "file-symlink-marker"
             (tramp-sh--read-from-buffer))
            ;; We cannot call `read', the file name isn't quoted.
            (forward-line)
            (buffer-substring (point) (line-end-position))))

         ;; Use Perl implementation.
         ((and (tramp-get-remote-perl v)
               (tramp-get-connection-property v "perl-file-spec")
               (tramp-get-connection-property v "perl-cwd-realpath"))
          (tramp-maybe-send-script
           v tramp-perl-file-truename "tramp_perl_file_truename")
          (tramp-send-command-and-check
           v (format "tramp_perl_file_truename %s"
                     (tramp-shell-quote-argument localname)))
          (with-current-buffer (tramp-get-connection-buffer v)
            (goto-char (point-min))
            (tramp-set-file-property
             v localname "file-symlink-marker"
             (tramp-sh--read-from-buffer))
            (tramp-sh--read-from-buffer)))

         ;; Do it yourself.
         (else (tramp-file-local-name
                (tramp-handle-file-truename filename))))))

    ;; Basic functions.

    (define (tramp-sh-handle-file-exists-p filename)
      ;; GNU Emacs's `tramp-sh-handle-file-exists-p' (`tramp-sh.el:1406').
      (tramp-skeleton-file-exists-p filename
        (tramp-send-command-and-check
         v
         (format
          "%s %s"
          (tramp-get-file-exists-command v)
          (tramp-shell-quote-argument localname)))))

    (define (tramp-sh-handle-file-attributes filename . rest)
      ;; GNU Emacs's `tramp-sh-handle-file-attributes' (`tramp-sh.el:1416').
      ;; The result is cached in `tramp-convert-file-attributes'.
      ;; Don't modify `last-coding-system-used' by accident.
      (let ((id-format (if (pair? rest) (car rest) #f))
            (saved-coding-system (*last-coding-system-used*)))
        (parameterize ((*last-coding-system-used* saved-coding-system))
          (with-parsed-tramp-file-name (expand-file-name filename) #f
            (tramp-convert-file-attributes
             v localname id-format
             (cond
              ((tramp-get-remote-stat v)
               (tramp-do-file-attributes-with-stat v localname))
              ((tramp-get-remote-perl v)
               (tramp-do-file-attributes-with-perl v localname))
              (else
               (tramp-do-file-attributes-with-ls v localname))))))))

    (define (tramp-do-file-attributes-with-ls vec localname)
      ;; GNU Emacs's `tramp-do-file-attributes-with-ls'
      ;; (`tramp-sh.el:1447').
      (tramp-message vec 5 "file attributes with ls: %s" localname)
      (let ((tramp-ls-file-attributes
             (format tramp-ls-file-attributes
                     (tramp-get-ls-command vec)
                     ;; On systems which have no quoting style, file
                     ;; names with special characters could fail.
                     (tramp-sh--quoting-style-options vec)
                     (tramp-get-ls-command vec)
                     (if (tramp-remote-selinux-p vec) "Z" "")
                     (tramp-sh--quoting-style-options vec)))
            (symlinkp #f) (dirp #f)
            (res-inode #f) (res-filemodes #f) (res-numlinks #f)
            (res-uid-string #f) (res-gid-string #f)
            (res-uid-integer #f) (res-gid-integer #f)
            (res-size #f) (res-symlink-target #f) (res-context #f))
        (tramp-maybe-send-script
         vec tramp-ls-file-attributes "tramp_ls_file_attributes")
        (when (tramp-send-command-and-check
               vec (format "tramp_ls_file_attributes %s"
                           (tramp-shell-quote-argument localname)))
          ;; Parse `ls -l' output ...
          (with-current-buffer (tramp-get-buffer vec)
            (when (> (buffer-size) 0)
              (goto-char (point-min))
              ;; ... inode
              (set! res-inode (tramp-sh--read-from-buffer))
              ;; ... file mode flags
              (set! res-filemodes
                    (symbol-name (tramp-sh--read-from-buffer)))
              ;; ... number links
              (set! res-numlinks (tramp-sh--read-from-buffer))
              ;; ... uid and gid
              (set! res-uid-string (tramp-sh--read-from-buffer))
              (set! res-gid-string (tramp-sh--read-from-buffer))
              (when (natnump res-uid-string)
                (set! res-uid-string
                      (number-to-string res-uid-string)))
              (unless (string? res-uid-string)
                (set! res-uid-string (symbol-name res-uid-string)))
              (when (natnump res-gid-string)
                (set! res-gid-string
                      (number-to-string res-gid-string)))
              (unless (string? res-gid-string)
                (set! res-gid-string (symbol-name res-gid-string)))
              ;; ... size
              (set! res-size (tramp-sh--read-from-buffer))
              ;; From the file modes, figure out other stuff.
              (set! symlinkp (char=? #\l (string-ref res-filemodes 0)))
              (set! dirp (char=? #\d (string-ref res-filemodes 0)))
              ;; If symlink, find out file name pointed to.
              (when symlinkp
                (search-forward "-> ")
                (set! res-symlink-target
                      (if (looking-at-p "\"")
                          (tramp-sh--read-from-buffer)
                          (buffer-substring (point) (line-end-position)))))
              (forward-line)
              ;; ... file mode flags
              (tramp-sh--read-from-buffer)
              ;; ... number links
              (tramp-sh--read-from-buffer)
              ;; ... uid and gid
              (set! res-uid-integer (tramp-sh--read-from-buffer))
              (set! res-gid-integer (tramp-sh--read-from-buffer))
              (unless (numberp res-uid-integer)
                (set! res-uid-integer tramp-unknown-id-integer))
              (unless (numberp res-gid-integer)
                (set! res-gid-integer tramp-unknown-id-integer))
              ;; ... SELinux context
              (when (tramp-remote-selinux-p vec)
                (set! res-context (tramp-sh--read-from-buffer))
                (set! res-context (symbol-name res-context)))

              ;; Return data gathered.
              (list
               ;; 0. t for directory, string (name linked to) for symbolic
               ;; link, or nil.
               (or dirp res-symlink-target)
               ;; 1. Number of links to file.
               res-numlinks
               ;; 2. File uid.
               (cons res-uid-string res-uid-integer)
               ;; 3. File gid.
               (cons res-gid-string res-gid-integer)
               ;; 4. Last access time.
               ;; 5. Last modification time.
               ;; 6. Last status change time.
               tramp-time-dont-know tramp-time-dont-know tramp-time-dont-know
               ;; 7. Size in bytes (-1, if number is out of range).
               res-size
               ;; 8. File modes, as a string of ten letters or dashes as
               ;; in ls -l.
               res-filemodes
               ;; 9. t if file's gid would change if file were deleted and
               ;; recreated.  Will be set in `tramp-convert-file-attributes'.
               #t
               ;; 10. Inode number.
               res-inode
               ;; 11. Device number.  Will be replaced by a virtual device
               ;; number.
               -1
               ;; 12. SELinux context.  Will be extracted in
               ;; `tramp-convert-file-attributes'.
               res-context))))))

    (define (tramp-do-file-attributes-with-perl vec localname)
      ;; GNU Emacs's `tramp-do-file-attributes-with-perl'
      ;; (`tramp-sh.el:1548').
      (tramp-message vec 5 "file attributes with perl: %s" localname)
      (tramp-maybe-send-script
       vec tramp-perl-file-attributes "tramp_perl_file_attributes")
      (tramp-send-command-and-read
       vec (format "tramp_perl_file_attributes %s"
                   (tramp-shell-quote-argument localname))))

    (define (tramp-do-file-attributes-with-stat vec localname)
      ;; GNU Emacs's `tramp-do-file-attributes-with-stat'
      ;; (`tramp-sh.el:1557').
      (tramp-message vec 5 "file attributes with stat: %s" localname)
      (cond
       ((tramp-remote-selinux-p vec)
        (tramp-maybe-send-script
         vec tramp-stat-file-attributes-with-selinux
         "tramp_stat_file_attributes_with_selinux")
        (tramp-send-command-and-read
         vec (format "tramp_stat_file_attributes_with_selinux %s"
                     (tramp-shell-quote-argument localname))))
       (else
        (tramp-maybe-send-script
         vec tramp-stat-file-attributes "tramp_stat_file_attributes")
        (tramp-send-command-and-read
         vec (format "tramp_stat_file_attributes %s"
                     (tramp-shell-quote-argument localname))))))

    (define (tramp-sh-handle-set-visited-file-modtime . rest)
      ;; GNU Emacs's `tramp-sh-handle-set-visited-file-modtime'
      ;; (`tramp-sh.el:1575').
      (let ((time-list (if (pair? rest) (car rest) #f)))
        (unless (buffer-file-name)
          (error "Can't set-visited-file-modtime: buffer `~a' not visiting a file"
                 (buffer-name (current-buffer))))
        (if time-list
            (tramp-run-real-handler
             'set-visited-file-modtime (list time-list))
            (let ((f (expand-file-name (buffer-file-name)))
                  (coding-system-used #f))
              (with-parsed-tramp-file-name f #f
                (parameterize ((*remote-file-name-inhibit-cache* #t))
                  (let* ((attr (file-attributes f))
                         (modtime (or (file-attribute-modification-time attr)
                                      tramp-time-doesnt-exist)))
                    (set! coding-system-used (*last-coding-system-used*))
                    (if (not (time-equal-p modtime tramp-time-dont-know))
                        (tramp-run-real-handler
                         'set-visited-file-modtime (list modtime))
                        (begin
                          (tramp-send-command
                           v
                           (format "%s -ild %s"
                                   (tramp-get-ls-command v)
                                   (tramp-shell-quote-argument localname)))
                          (set! attr
                                (buffer-substring (point)
                                                  (line-end-position)))))
                    (tramp-set-file-property
                     v localname "visited-file-modtime-ild" attr)
                    (*last-coding-system-used* coding-system-used)
                    #f)))))))

    (define (tramp-sh-handle-verify-visited-file-modtime . rest)
      ;; GNU Emacs's `tramp-sh-handle-verify-visited-file-modtime'
      ;; (`tramp-sh.el:1606').
      (let ((buf (if (pair? rest) (car rest) #f)))
        (with-current-buffer (or buf (current-buffer))
          (let ((f (buffer-file-name)))
            ;; There is no file visiting the buffer, or the buffer has no
            ;; recorded last modification time, or there is no established
            ;; connection.
            (if (or (not f)
                    (zerop (float-time (visited-file-modtime)))
                    (not (file-remote-p f #f 'connected)))
                #t
                (with-parsed-tramp-file-name f #f
                  (parameterize ((*remote-file-name-inhibit-cache* #t))
                    (let* ((attr (file-attributes f))
                           (modtime (file-attribute-modification-time attr))
                           (mt (visited-file-modtime)))
                      (cond
                       ;; File exists, and has a known modtime.
                       ((and attr
                             (not (time-equal-p modtime tramp-time-dont-know)))
                        (< (abs (tramp-time-diff modtime mt)) 2))
                       ;; Modtime has the don't know value.
                       (attr
                        (tramp-send-command
                         v
                         (format "%s -ild %s"
                                 (tramp-get-ls-command v)
                                 (tramp-shell-quote-argument localname)))
                        (with-current-buffer (tramp-get-buffer v)
                          (set! attr
                                (buffer-substring (point)
                                                  (line-end-position))))
                        (equal?
                         attr
                         (tramp-get-file-property
                          v localname "visited-file-modtime-ild" "")))
                       ;; If file does not exist, say it is not modified if
                       ;; and only if that agrees with the buffer's record.
                       (else (time-equal-p mt tramp-time-doesnt-exist)))))))))))

    (define (tramp-sh-handle-set-file-modes filename mode . rest)
      ;; GNU Emacs's `tramp-sh-handle-set-file-modes' (`tramp-sh.el:1649').
      (let ((flag (if (pair? rest) (car rest) #f)))
        ;; We need "chmod -h" when the flag is set.
        (if (or (not (eq? flag 'nofollow))
                (not (file-symlink-p filename))
                (tramp-get-remote-chmod-h (tramp-dissect-file-name filename)))
            (tramp-skeleton-set-file-modes-times-uid-gid filename
              ;; FIXME: extract the proper text from chmod's stderr.
              (tramp-barf-unless-okay
               v
               (format
                "chmod %s %o %s"
                (if (and (eq? flag 'nofollow) (tramp-get-remote-chmod-h v))
                    "-h" "")
                mode (tramp-shell-quote-argument localname))
               "Error while changing file's mode %s" filename))
            #f)))

    (define (tramp-sh-handle-set-file-times filename . rest)
      ;; GNU Emacs's `tramp-sh-handle-set-file-times' (`tramp-sh.el:1665').
      (let ((time (if (pair? rest) (car rest) #f))
            (flag (if (and (pair? rest) (pair? (cdr rest)))
                      (cadr rest) #f)))
        (tramp-skeleton-set-file-modes-times-uid-gid filename
          (if (tramp-get-remote-touch v)
              (tramp-send-command-and-check
               v (format
                  "env TZ=UTC0 %s %s %s %s"
                  (tramp-get-remote-touch v)
                  (if (tramp-get-connection-property v "touch-t")
                      (format
                       "-t %s"
                       (format-time-string "%Y%m%d%H%M.%S"
                                           (tramp-defined-time time) #t))
                      "")
                  (if (and (eq? flag 'nofollow)
                           (tramp-get-connection-property v "touch-h"))
                      "-h"
                      "")
                  (tramp-shell-quote-argument localname)))
              #f))))

    (define (tramp-sh-handle-get-home-directory vec . rest)
      ;; GNU Emacs's `tramp-sh-handle-get-home-directory'
      ;; (`tramp-sh.el:1684').
      (let ((user (if (pair? rest) (car rest) #f)))
        (if (tramp-send-command-and-check
             vec (format
                  "(echo %s)"
                  (tramp-shell-quote-argument
                   (concat "~" (or user (tramp-file-name-user vec))))))
            (with-current-buffer (tramp-get-buffer vec)
              (goto-char (point-min))
              (buffer-substring (point) (line-end-position)))
            #f)))

    (define (tramp-sh-handle-get-remote-uid vec id-format)
      ;; GNU Emacs's `tramp-sh-handle-get-remote-uid'
      ;; (`tramp-sh.el:1698').
      ;; The result is cached in `tramp-get-remote-uid'.
      (ignore-errors
        (cond
         ((tramp-get-remote-id vec)
          (tramp-send-command vec (tramp-get-remote-id vec)))
         ((tramp-get-remote-perl vec)
          (tramp-maybe-send-script vec tramp-perl-id "tramp_perl_id")
          (tramp-send-command vec "tramp_perl_id"))
         ((tramp-get-remote-python vec)
          (tramp-maybe-send-script vec tramp-python-id "tramp_python_id")
          (tramp-send-command vec "tramp_python_id")))
        (tramp-read-id-output vec)
        (tramp-get-connection-property
         vec (format "uid-%s" id-format))))

    (define (tramp-sh-handle-get-remote-gid vec id-format)
      ;; GNU Emacs's `tramp-sh-handle-get-remote-gid'
      ;; (`tramp-sh.el:1715').
      ;; The result is cached in `tramp-get-remote-gid'.
      (ignore-errors
        (cond
         ((tramp-get-remote-id vec)
          (tramp-send-command vec (tramp-get-remote-id vec)))
         ((tramp-get-remote-perl vec)
          (tramp-maybe-send-script vec tramp-perl-id "tramp_perl_id")
          (tramp-send-command vec "tramp_perl_id"))
         ((tramp-get-remote-python vec)
          (tramp-maybe-send-script vec tramp-python-id "tramp_python_id")
          (tramp-send-command vec "tramp_python_id")))
        (tramp-read-id-output vec)
        (tramp-get-connection-property
         vec (format "gid-%s" id-format))))

    (define (tramp-sh-handle-get-remote-groups vec id-format)
      ;; GNU Emacs's `tramp-sh-handle-get-remote-groups'
      ;; (`tramp-sh.el:1732').
      ;; The result is cached in `tramp-get-remote-groups'.
      (ignore-errors
        (cond
         ((tramp-get-remote-id vec)
          (tramp-send-command vec (tramp-get-remote-id vec)))
         ((tramp-get-remote-perl vec)
          (tramp-maybe-send-script vec tramp-perl-id "tramp_perl_id")
          (tramp-send-command vec "tramp_perl_id"))
         ((tramp-get-remote-python vec)
          (tramp-maybe-send-script vec tramp-python-id "tramp_python_id")
          (tramp-send-command vec "tramp_python_id")))
        (tramp-read-id-output vec)
        (tramp-get-connection-property
         vec (format "groups-%s" id-format))))

    (define (tramp-sh-handle-set-file-uid-gid filename . rest)
      ;; GNU Emacs's `tramp-sh-handle-set-file-uid-gid'
      ;; (`tramp-sh.el:1749').
      (let ((uid (if (pair? rest) (car rest) #f))
            (gid (if (and (pair? rest) (pair? (cdr rest)))
                     (cadr rest) #f)))
        (tramp-skeleton-set-file-modes-times-uid-gid filename
          ;; Don't modify `last-coding-system-used' by accident.
          (let ((saved-coding-system (*last-coding-system-used*)))
            (parameterize ((*last-coding-system-used* saved-coding-system))
              (if (and (zerop (user-uid)) (tramp-local-host-p v))
                  ;; If we are root on the local host, we can do it directly.
                  (tramp-set-file-uid-gid localname uid gid)
                  (let ((uid (or (and (natnump uid) uid)
                                 (tramp-get-remote-uid v 'integer)))
                        (gid (or (and (natnump gid) gid)
                                 (tramp-get-remote-gid v 'integer))))
                    (tramp-send-command
                     v (format
                        "chown %d:%d %s" uid gid
                        (tramp-shell-quote-argument localname))))))))))

    (define (tramp-remote-selinux-p vec)
      ;; GNU Emacs's `tramp-remote-selinux-p' (`tramp-sh.el:1770').
      (with-tramp-connection-property (tramp-get-process vec) "selinux-p"
        (tramp-send-command-and-check vec "selinuxenabled")))

    (define (tramp-sh-handle-file-selinux-context filename)
      ;; GNU Emacs's `tramp-sh-handle-file-selinux-context'
      ;; (`tramp-sh.el:1775').
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (with-tramp-file-property v localname "file-selinux-context"
          (let ((context (list #f #f #f #f))
                (regexp (rx
                         (group (+ (any "_" alnum))) ":"
                         (group (+ (any "_" alnum))) ":"
                         (group (+ (any "_" alnum))) ":"
                         (group (+ (any "_" alnum))))))
            (when (and (tramp-remote-selinux-p v)
                       (tramp-send-command-and-check
                        v (format
                           "%s -d -Z %s"
                           (tramp-get-ls-command v)
                           (tramp-shell-quote-argument localname))))
              (with-current-buffer (tramp-get-connection-buffer v)
                (goto-char (point-min))
                (when (search-forward-regexp regexp (line-end-position) #t)
                  (set! context
                        (list (match-string 1) (match-string 2)
                              (match-string 3) (match-string 4))))))
            ;; Return the context.
            context))))

    (define (tramp-sh-handle-set-file-selinux-context filename context)
      ;; GNU Emacs's `tramp-sh-handle-set-file-selinux-context'
      ;; (`tramp-sh.el:1799').
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (if (and (pair? context) (tramp-remote-selinux-p v))
            (let ((user (and (string? (nth 0 context)) (nth 0 context)))
                  (role (and (string? (nth 1 context)) (nth 1 context)))
                  (type (and (string? (nth 2 context)) (nth 2 context)))
                  (range (and (string? (nth 3 context)) (nth 3 context))))
              (if (tramp-send-command-and-check
                   v (format "chcon %s %s %s %s %s"
                             (if user (format "--user=%s" user) "")
                             (if role (format "--role=%s" role) "")
                             (if type (format "--type=%s" type) "")
                             (if range (format "--range=%s" range) "")
                             (tramp-shell-quote-argument localname)))
                  (begin
                    (if (and user role type range)
                        (tramp-set-file-property
                         v localname "file-selinux-context" context)
                        (tramp-flush-file-property
                         v localname "file-selinux-context"))
                    #t)
                  #f))
            #f)))

    (define (tramp-remote-acl-p vec)
      ;; GNU Emacs's `tramp-remote-acl-p' (`tramp-sh.el:1821').
      (with-tramp-connection-property (tramp-get-process vec) "acl-p"
        (tramp-send-command-and-check vec "getfacl /")))

    (define (tramp-sh-handle-file-acl filename)
      ;; GNU Emacs's `tramp-sh-handle-file-acl' (`tramp-sh.el:1826').
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (with-tramp-file-property v localname "file-acl"
          (if (and (tramp-remote-acl-p v)
                   (tramp-send-command-and-check
                    v (format
                       "getfacl -ac %s"
                       (tramp-shell-quote-argument localname))))
              (with-current-buffer (tramp-get-connection-buffer v)
                (goto-char (point-max))
                (delete-blank-lines)
                (if (> (point-max) (point-min))
                    (substring-no-properties (buffer-string))
                    #f))
              #f))))

    (define (tramp-sh-handle-set-file-acl filename acl-string)
      ;; GNU Emacs's `tramp-sh-handle-set-file-acl' (`tramp-sh.el:1841').
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (if (and (string? acl-string) (tramp-remote-acl-p v)
                 (begin
                   (tramp-send-command
                    v (format "setfacl --set-file=- %s <<'%s'\n%s\n%s\n"
                              (tramp-shell-quote-argument localname)
                              tramp-end-of-heredoc
                              acl-string
                              tramp-end-of-heredoc))
                   (tramp-send-command-and-check v #f)))
            ;; Success.
            (begin
              (tramp-set-file-property v localname "file-acl" acl-string)
              #t)
            ;; In case of errors, we return nil.
            (begin
              (tramp-flush-file-property v localname "file-acl")
              #f))))

    ;; Simple functions using the `test' command.

    (define (tramp-sh-handle-file-executable-p filename)
      ;; GNU Emacs's `tramp-sh-handle-file-executable-p'
      ;; (`tramp-sh.el:1863').
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (with-tramp-file-property v localname "file-executable-p"
          ;; Examine `file-attributes' cache to see if request can be
          ;; satisfied without remote operation.
          (or (tramp-check-cached-permissions v #\x)
              (tramp-check-cached-permissions v #\s)
              (tramp-check-cached-permissions v #\t)
              (tramp-run-test v "-x" localname)))))

    (define (tramp-sh-handle-file-readable-p filename)
      ;; GNU Emacs's `tramp-sh-handle-file-readable-p' (`tramp-sh.el:1874').
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (with-tramp-file-property v localname "file-readable-p"
          ;; Examine `file-attributes' cache to see if request can be
          ;; satisfied without remote operation.
          (or (tramp-handle-file-readable-p filename)
              (tramp-run-test v "-r" localname)))))

    ;; Functions implemented using the basic functions above.

    (define (tramp-sh-handle-file-directory-p filename)
      ;; GNU Emacs's `tramp-sh-handle-file-directory-p'
      ;; (`tramp-sh.el:1885').
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        ;; `file-directory-p' is used as predicate for file name completion.
        ;; Sometimes, when a connection is not established yet, it is
        ;; desirable to return t immediately for "/method:foo:".  It can
        ;; be expected that this is always a directory.
        (or (tramp-string-empty-or-nil-p localname)
            (with-tramp-file-property v localname "file-directory-p"
              (if-let*
                  ((truename (tramp-get-file-property
                              v localname "file-truename"))
                   ((tramp-file-property-p
                     v (tramp-file-local-name truename) "file-attributes")))
                  (eq? (file-attribute-type
                        (tramp-get-file-property
                         v (tramp-file-local-name truename)
                         "file-attributes"))
                       #t)
                  (tramp-run-test v "-d" localname))))))

    (define (tramp-sh-handle-file-writable-p filename)
      ;; GNU Emacs's `tramp-sh-handle-file-writable-p'
      ;; (`tramp-sh.el:1904').
      (with-parsed-tramp-file-name (expand-file-name filename) #f
        (with-tramp-file-property v localname "file-writable-p"
          (if (file-exists-p filename)
              ;; Examine `file-attributes' cache to see if request can be
              ;; satisfied without remote operation.
              (or (tramp-check-cached-permissions v #\w)
                  (tramp-run-test v "-w" localname))
              ;; If file doesn't exist, check if directory is writable.
              (and (file-directory-p (file-name-directory filename))
                   (file-writable-p (file-name-directory filename)))))))

    (define (tramp-sh-handle-file-ownership-preserved-p
             filename . rest)
      ;; GNU Emacs's `tramp-sh-handle-file-ownership-preserved-p'
      ;; (`tramp-sh.el:1917').
      (let ((group (if (pair? rest) (car rest) #f)))
        (with-parsed-tramp-file-name (expand-file-name filename) #f
          (with-tramp-file-property
              v localname
              (format "file-ownership-preserved-p%s"
                      (if group "-group" ""))
            (let ((attributes (file-attributes filename 'integer)))
              ;; Return t if the file doesn't exist, since it's true that
              ;; no information would be lost by an (attempted) delete and
              ;; create.
              (or (not attributes)
                  (and
                   (= (file-attribute-user-id attributes)
                      (tramp-get-remote-uid v 'integer))
                   (or (not group)
                       ;; On BSD-derived systems files always inherit the
                       ;; parent directory's group, so skip the group-gid
                       ;; test.
                       (tramp-check-remote-uname v tramp-bsd-unames)
                       (= (file-attribute-group-id attributes)
                          (tramp-get-remote-gid v 'integer))
                       ;; FIXME: `file-ownership-preserved-p' tests also the
                       ;; ownership of the parent directory.  We don't.
                       ))))))))


    (define (tramp-sh-handle-directory-files-and-attributes
             directory . rest)
      ;; GNU Emacs's `tramp-sh-handle-directory-files-and-attributes'
      ;; (`tramp-sh.el:1943').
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
                            (pair? (cddr rest)) (pair? (cdddr rest))
                            (pair? (cdr (cdddr rest))))
                       (car (cddddr rest)) #f)))
        (tramp-skeleton-directory-files-and-attributes
            directory full match nosort id-format count
          (cond
           ((tramp-get-remote-stat v)
            (tramp-do-directory-files-and-attributes-with-stat
             v localname))
           ((tramp-get-remote-perl v)
            (tramp-do-directory-files-and-attributes-with-perl
             v localname))))))

    (define (tramp-do-directory-files-and-attributes-with-perl
             vec localname)
      ;; GNU Emacs's `tramp-do-directory-files-and-attributes-with-perl'
      ;; (`tramp-sh.el:1957').
      (tramp-message
       vec 5 "directory-files-and-attributes with perl: %s" localname)
      (tramp-maybe-send-script
       vec tramp-perl-directory-files-and-attributes
       "tramp_perl_directory_files_and_attributes")
      (let ((object
             (tramp-send-command-and-read
              vec (format "tramp_perl_directory_files_and_attributes %s"
                          (tramp-shell-quote-argument localname)))))
        (when (string? object)
          (tramp-error vec 'remote-file-error object))
        object))

    (define (tramp-do-directory-files-and-attributes-with-stat
             vec localname)
      ;; GNU Emacs's `tramp-do-directory-files-and-attributes-with-stat'
      ;; (`tramp-sh.el:1971').
      (tramp-message
       vec 5 "directory-files-and-attributes with stat: %s" localname)
      (cond
       ((tramp-remote-selinux-p vec)
        (tramp-maybe-send-script
         vec tramp-stat-directory-files-and-attributes-with-selinux
         "tramp_stat_directory_files_and_attributes_with_selinux")
        (tramp-send-command-and-read
         vec (format "tramp_stat_directory_files_and_attributes_with_selinux %s"
                     (tramp-shell-quote-argument localname))))
       (else
        (tramp-maybe-send-script
         vec tramp-stat-directory-files-and-attributes
         "tramp_stat_directory_files_and_attributes")
        (tramp-send-command-and-read
         vec (format "tramp_stat_directory_files_and_attributes %s"
                     (tramp-shell-quote-argument localname))))))

    ;; This function should return "foo/" for directories and "bar" for
    ;; files.
    (define (tramp-sh-handle-file-name-all-completions
             filename directory)
      ;; GNU Emacs's `tramp-sh-handle-file-name-all-completions'
      ;; (`tramp-sh.el:1992').
      (tramp-skeleton-file-name-all-completions filename directory
        (with-parsed-tramp-file-name (expand-file-name directory) #f
          (let ((result '()))
            ;; Get a list of directories and files, including reliably
            ;; tagging the directories with a trailing "/".
            (if (tramp-get-remote-perl v)
                (tramp-maybe-send-script
                 v tramp-perl-file-name-all-completions
                 "tramp_perl_file_name_all_completions")
                (tramp-maybe-send-script
                 v tramp-shell-file-name-all-completions
                 "tramp_shell_file_name_all_completions"))

            (for-each
             (lambda (elt)
               ;; Don't cache "." and "..".
               (when (string-match-p
                      directory-files-no-dot-files-regexp
                      (file-name-nondirectory (car elt)))
                 (tramp-set-file-property
                  v (car elt) "file-exists-p" (nth 1 elt))
                 (tramp-set-file-property
                  v (car elt) "file-readable-p" (nth 2 elt))
                 (tramp-set-file-property
                  v (car elt) "file-directory-p" (nth 3 elt))
                 (tramp-set-file-property
                  v (car elt) "file-executable-p" (nth 4 elt)))
               (set! result
                     (cons (file-name-nondirectory (car elt)) result)))
             (or (tramp-send-command-and-read
                  v (format
                     "%s %s"
                     (if (tramp-get-remote-perl v)
                         "tramp_perl_file_name_all_completions"
                         "tramp_shell_file_name_all_completions")
                     (tramp-shell-quote-argument localname))
                  'noerror)
                 '()))
            result))))

    ;; cp, mv and ln

    (define (tramp-sh-handle-add-name-to-file
             filename newname . rest)
      ;; GNU Emacs's `tramp-sh-handle-add-name-to-file'
      ;; (`tramp-sh.el:2032').
      (let ((ok-if-already-exists (if (pair? rest) (car rest) #f)))
        (unless (tramp-equal-remote filename newname)
          (with-parsed-tramp-file-name
              (if (tramp-tramp-file-p filename) filename newname) #f
            (tramp-error
             v 'file-error
             "add-name-to-file: %s"
             "only implemented for same method, same user, same host")))
        (with-parsed-tramp-file-name (expand-file-name filename) v1
          (with-parsed-tramp-file-name (expand-file-name newname) v2
            (let ((ln (and v1 (tramp-get-remote-ln v1))))

              ;; Do the 'confirm if exists' thing.
              (when (file-exists-p newname)
                ;; What to do?
                (if (or (not ok-if-already-exists) ; not allowed to exist
                        (and (numberp ok-if-already-exists)
                             (not (yes-or-no-p
                                   (format
                                    "File %s already exists; make it a link anyway?"
                                    v2-localname)))))
                    (tramp-error v2 'file-already-exists newname)
                    (delete-file newname)))
              (tramp-flush-file-properties v2 v2-localname)
              (tramp-barf-unless-okay
               v1
               (format "%s %s %s" ln
                       (tramp-shell-quote-argument v1-localname)
                       (tramp-shell-quote-argument v2-localname))
               "error with add-name-to-file, see buffer `%s' for details"
               (buffer-name)))))))


    ;;------------------------------------------------------------------
    ;; Directory/file creation and deletion, and file-name expansion
    ;; (`tramp-sh.el:2684'-`:2930'), placed here as the next handler slice.
    ;;------------------------------------------------------------------

    (define (tramp-sh-handle-make-directory dir . rest)
      ;; GNU Emacs's `tramp-sh-handle-make-directory' (`tramp-sh.el:2684').
      (let ((parents (if (pair? rest) (car rest) #f)))
        (tramp-skeleton-make-directory dir parents
          (tramp-barf-unless-okay
           v (format "%s -m %#o %s"
                     "mkdir" (default-file-modes)
                     (tramp-shell-quote-argument localname))
           "Couldn't make directory %s" dir))))

    (define (tramp-sh-handle-delete-directory directory . rest)
      ;; GNU Emacs's `tramp-sh-handle-delete-directory'
      ;; (`tramp-sh.el:2693').
      (let ((recursive (if (pair? rest) (car rest) #f))
            (trash (if (and (pair? rest) (pair? (cdr rest)))
                       (cadr rest) #f)))
        (tramp-skeleton-delete-directory directory recursive trash
          (tramp-barf-unless-okay
           v (format "cd / && %s %s"
                     (if recursive "rm -rf" "rmdir")
                     (tramp-shell-quote-argument localname))
           "Couldn't delete %s" directory))))

    (define (tramp-sh-handle-delete-file filename . rest)
      ;; GNU Emacs's `tramp-sh-handle-delete-file' (`tramp-sh.el:2702').
      (let ((trash (if (pair? rest) (car rest) #f)))
        (tramp-skeleton-delete-file filename trash
          (tramp-barf-unless-okay
           v (format "rm -f %s" (tramp-shell-quote-argument localname))
           "Couldn't delete %s" filename))))

    (define (tramp-sh-handle-dired-compress-file file)
      ;; GNU Emacs's `tramp-sh-handle-dired-compress-file' (Emacs 31.1's
      ;; compatibility handler; Emacs 32 removed it because
      ;; `dired-compress-file' is a default handler since 29.1).
      ;; Starting with Emacs 29.1, `dired-compress-file' is performed by
      ;; the default handler, and the real function is called with Tramp's
      ;; handlers inhibited.
      ;;--------------------------------------------------------------
      (tramp-run-real-handler 'dired-compress-file (list file)))

    (tramp-register-operation-function! 'dired-compress-file dired-compress-file)

    (define (%tramp-sh-nonnil? value)
      ;; Emacs's nil is #f or '() here; every truth test on an optional
      ;; argument or a property value goes through this.
      (and value (not (null? value))))

    (define (%tramp-sh-char-byte-length ch)
      ;; The number of bytes CH occupies in Emacs's multibyte internal
      ;; representation (`string-bytes' for a character): UTF-8 length
      ;; for ordinary characters. The tree buffer stores no byte8
      ;; characters through `tramp-get-buffer-string' (they are mapped to
      ;; U+FFFD at that boundary), so UTF-8 is the whole of the rule here.
      (let ((cp (char->integer ch)))
        (cond ((< cp #x80) 1)
              ((< cp #x800) 2)
              ((< cp #x10000) 3)
              (else 4))))

    (define (%tramp-sh-byte-positions beg end)
      ;; GNU Emacs's `tramp-sh-handle-insert-directory' temporarily makes
      ;; the buffer unibyte so `ls --dired' positions are buffer
      ;; positions. This tree has no unibyte buffers (AGENTS.md), so build
      ;; a vector mapping each 0-based byte offset in [BEG, END) to its
      ;; absolute character position instead. Only byte offsets at
      ;; character boundaries are used by `ls --dired'.
      (let loop ((pos beg) (total 0))
        (if (>= pos end)
            (let ((mapping (make-vector (+ total 1) #f)))
              (let fill ((pos beg) (byte 0))
                (if (>= pos end)
                    (begin
                      (vector-set! mapping byte end)
                      mapping)
                    (let* ((len (%tramp-sh-char-byte-length (char-after pos))))
                      (vector-set! mapping byte pos)
                      (let inner ((k 1))
                        (when (<= k len)
                          (vector-set! mapping (+ byte k) (+ pos 1))
                          (inner (+ k 1))))
                      (fill (+ pos 1) (+ byte len))))))
            (loop (+ pos 1)
                  (+ total
                     (%tramp-sh-char-byte-length (char-after pos)))))))

    (define (%tramp-sh-read-number)
      ;; `(read (current-buffer))' of the next number at point, advancing
      ;; point past it. The reader is Scheme's (`read-from-string').
      (let* ((start (point))
             (rest (buffer-substring-no-properties start (point-max)))
             (pair (read-from-string rest)))
        (goto-char (+ start (cdr pair)))
        (car pair)))

    (define (tramp-sh-handle-insert-directory filename switches . rest)
      ;; GNU Emacs's `tramp-sh-handle-insert-directory'
      ;; (`tramp-sh.el:2709').
      (let ((wildcard (if (pair? rest) (car rest) #f))
            (full-directory-p (if (and (pair? rest) (pair? (cdr rest)))
                                  (cadr rest) #f)))
        (if (not (%tramp-sh-nonnil? (*ls-lisp-use-insert-directory-program*)))
            (tramp-handle-insert-directory
             filename switches wildcard full-directory-p)
            (begin
              (unless (%tramp-sh-nonnil? switches) (set! switches ""))
              ;; Check, whether directory is accessible.
              (unless (%tramp-sh-nonnil? wildcard)
                (access-file filename "Reading directory"))
              (with-parsed-tramp-file-name (expand-file-name filename) #f
                (with-tramp-progress-reporter
                    v 0 (format "Opening directory %s" filename)
                  (let ((dired (tramp-get-ls-command-with v "--dired")))
                    (when (string? switches)
                      (set! switches (string-split switches)))
                    ;; Newer coreutils versions of ls (9.5 and up) imply
                    ;; long format output when "--dired" is given.
                    ;; Suppress this implicit rule.
                    (when dired
                      (let ((tem switches))
                        (parameterize ((*case-fold-search* #f))
                          (catch 'long
                            (lambda ()
                              (let loop ()
                                (when (pair? tem)
                                  (when (and (not (string-match-p "--" (car tem)))
                                             (string-match-p "l" (car tem)))
                                    (throw 'long #f))
                                  (set! tem (cdr tem))
                                  (loop)))
                              (set! dired #f))
                            (lambda args #f)))))
                    (set! switches
                          (append
                           switches
                           (string-split (tramp-sh--quoting-style-options v))
                           (if dired (list dired) '())))
                    (unless dired
                      (set! switches
                            (seq-difference switches '("-N" "--dired")))))
                  (when (%tramp-sh-nonnil? wildcard)
                    (set! wildcard
                          (tramp-run-real-handler
                           'file-name-nondirectory (list localname)))
                    (set! localname
                          (tramp-run-real-handler
                           'file-name-directory (list localname))))
                  (unless (or (%tramp-sh-nonnil? full-directory-p)
                              (member "-d" switches))
                    (set! switches (append switches '("-d"))))
                  (set! switches (seq-uniq switches))
                  (set! switches
                        (mapconcat tramp-shell-quote-argument switches " "))
                  (when (%tramp-sh-nonnil? wildcard)
                    (set! switches (concat switches " " wildcard)))
                  (tramp-message
                   v 4 "Inserting directory `ls %s %s', wildcard %s, fulldir %s"
                   switches filename
                   (if (%tramp-sh-nonnil? wildcard) "yes" "no")
                   (if (%tramp-sh-nonnil? full-directory-p) "yes" "no"))
                  ;; If `full-directory-p', we just say `ls -l FILENAME'.
                  ;; Else we chdir to the parent directory, then say
                  ;; `ls -ld BASENAME'.
                  (if (%tramp-sh-nonnil? full-directory-p)
                      (tramp-send-command
                       v (format "%s %s %s 2>%s"
                                 (tramp-get-ls-command v)
                                 switches
                                 (if (%tramp-sh-nonnil? wildcard)
                                     localname
                                     (tramp-shell-quote-argument
                                      (concat localname ".")))
                                 (tramp-get-remote-null-device v)))
                      (begin
                        (tramp-barf-unless-okay
                         v (format "cd %s"
                                   (tramp-shell-quote-argument
                                    (tramp-run-real-handler
                                     'file-name-directory (list localname))))
                         "Couldn't `cd %s'"
                         (tramp-shell-quote-argument
                          (tramp-run-real-handler
                           'file-name-directory (list localname))))
                        (tramp-send-command
                         v (format "%s %s %s 2>%s"
                                   (tramp-get-ls-command v)
                                   switches
                                   (if (or (%tramp-sh-nonnil? wildcard)
                                           (tramp-string-empty-or-nil-p
                                            (tramp-run-real-handler
                                             'file-name-nondirectory
                                             (list localname))))
                                       ""
                                       (tramp-shell-quote-argument
                                        (tramp-run-real-handler
                                         'file-name-nondirectory
                                         (list localname))))
                                   (tramp-get-remote-null-device v)))))
                  (let ((beg-marker (copy-marker (point) #f))
                        (end-marker (copy-marker (point) #t)))
                    ;; We cannot use `insert-buffer-substring' because the
                    ;; Tramp buffer changes its contents before insertion
                    ;; due to calling `expand-file-name' and alike.
                    (insert (tramp-get-buffer-string (tramp-get-buffer v)))
                    ;; Named departure: no `set-buffer-multibyte'. The
                    ;; buffer is code points throughout this tree; the
                    ;; `--dired' byte offsets are translated by
                    ;; `%tramp-sh-byte-positions' below.
                    (save-restriction
                      (narrow-to-region beg-marker end-marker)
                      ;; Check for "--dired" output.
                      (when (search-backward-regexp
                             (rx bol "//DIRED//" (+ blank)
                                 (group (+ nonl)) eol)
                             #f 'noerror)
                        (let ((beg (match-beginning 1))
                              (end (match-end 0))
                              (positions
                               (%tramp-sh-byte-positions
                                (point-min) (point-max))))
                          ;; Now read the numeric positions of file names.
                          (goto-char beg)
                          (let loop ()
                            (when (< (point) end)
                              (let* ((start
                                      (vector-ref positions
                                                  (%tramp-sh-read-number)))
                                     (finish
                                      (vector-ref positions
                                                  (%tramp-sh-read-number)))
                                     (ch (char-after finish)))
                                (if (and ch
                                         (or (char=? ch #\newline)
                                             (char=? ch #\space)))
                                    ;; End is followed by \n or by " -> ".
                                    (put-text-property
                                     start finish 'dired-filename #t)))
                              (loop)))))
                      ;; Remove trailing lines.
                      (goto-char (point-max))
                      (let loop ()
                        (when (search-backward-regexp
                               (rx bol "//") #f 'noerror)
                          (let ((line-beg (match-beginning 0)))
                            (forward-line 1)
                            (delete-region line-beg (point)))
                          (loop))))

                    (save-restriction
                      (narrow-to-region beg-marker end-marker)
                      ;; Some busyboxes are reluctant to discard colors.
                      (unless (string-search
                               "color"
                               (tramp-get-connection-property v "ls" ""))
                        (goto-char (point-min))
                        (let loop ()
                          (when (search-forward-regexp
                                 ansi-color-control-seq-regexp #f #t)
                            (replace-match "")
                            (loop))))

                      ;; Now decode what read if necessary.
                      (let ((coding (or (*coding-system-for-read*) 'undecided))
                            (coding-no-eol #f))
                        ;; Named departure: no `file-name-coding-system' or
                        ;; `default-file-name-coding-system' exist in this
                        ;; tree; `coding-system-for-read' or `undecided' is
                        ;; the whole chain. `enable-multibyte-characters' is
                        ;; always true here (no unibyte buffers), so the
                        ;; Emacs guard's first conjunct is constant true.
                        (when (not (memq (coding-system-base coding)
                                         '(raw-text no-conversion)))
                          (if (eq? (coding-system-base coding) 'undecided)
                              (set! coding
                                    (detect-coding-region
                                     (point-min) (point) #t)))
                          (unless (eq? (coding-system-base coding) 'undecided)
                            (set! coding-no-eol
                                  (coding-system-change-eol-conversion
                                   coding 'unix))
                            (goto-char (point-min))
                            (let loop ()
                              (unless (eobp)
                                (let ((pos (point))
                                      (val (get-text-property
                                            (point) 'dired-filename)))
                                  (goto-char
                                   (next-single-property-change
                                    (point) 'dired-filename
                                    #f (point-max)))
                                  ;; Force no eol conversion on a file
                                  ;; name, so that CR is preserved.
                                  (decode-coding-region
                                   pos (point)
                                   (if val coding-no-eol coding))
                                  (when val
                                    (put-text-property
                                     pos (point) 'dired-filename #t))
                                  (loop)))))))

                      ;; The inserted file could be from somewhere else.
                      (when (and (not (%tramp-sh-nonnil? wildcard))
                                 (not (%tramp-sh-nonnil? full-directory-p)))
                        (goto-char (point-max))
                        (when (file-symlink-p filename)
                          (goto-char
                           (search-backward "->" (point-min) 'noerror)))
                        (search-backward
                         (if (directory-name-p filename)
                             "."
                             (file-name-nondirectory filename))
                         (point-min) 'noerror)
                        (replace-match (file-relative-name filename) #t)))
                    (let ((result (goto-char end-marker)))
                      (set-marker beg-marker #f)
                      (set-marker end-marker #f)
                      result))))))))

    (define (tramp-sh-handle-expand-file-name name . rest)
      ;; GNU Emacs's `tramp-sh-handle-expand-file-name' (`tramp-sh.el:2888').
      (let ((dir (if (pair? rest) (car rest) #f)))
        (tramp-skeleton-expand-file-name name dir
          ;; Tilde expansion if necessary.  This needs a shell which
          ;; groks tilde expansion!  The function `tramp-find-shell' is
          ;; supposed to find such a shell on the remote host.  Please
          ;; tell me about it when this doesn't work on your system.
          (when (string-match
                 (rx bos "~" (group (* (not "/"))) (group (* nonl)) eos)
                 localname)
            (let ((uname (match-string 1 localname))
                  (fname (match-string 2 localname))
                  (hname #f))
              ;; We cannot simply apply "~/", because under sudo "~/" is
              ;; expanded to the local user home directory but to the
              ;; root home directory.  On the other hand, using always
              ;; the default user name for tilde expansion is not
              ;; appropriate either, because ssh and companions might
              ;; use a user name from the config file.
              (when (and (tramp-string-empty-or-nil-p uname)
                         (string-match-p
                          (rx bos
                              (| "su" "surs" "sudo" "sudors" "doas"
                                 "run0" "ksu")
                              eos)
                          method))
                (set! uname user))
              (set! hname (tramp-get-home-directory v uname))
              (when hname
                (set! localname (concat hname fname))))))))

    ;;------------------------------------------------------------------
    ;; Remote process helpers (`tramp-sh.el:3178'-`:3306').
    ;;------------------------------------------------------------------

    (define (tramp-sh-get-signal-strings vec)
      ;; GNU Emacs's `tramp-sh-get-signal-strings' (`tramp-sh.el:3178').
      (with-tramp-connection-property
          vec
          (concat "signal-strings-"
                  (tramp-get-method-parameter vec 'tramp-remote-shell))
        (call-with-buffer-local
         'default-directory (tramp-make-tramp-file-name vec 'noloc)
         (lambda ()
           (let ((signals #f) (res #f))
             (set! signals
                   (cons 0 (string-split (shell-command-to-string "kill -l")
                                         #f 'omit)))
             ;; Sanity check.  Sometimes, the first entry is "0", although
             ;; we don't expect it.  Remove it.
             (when (and (string? (cadr signals))
                        (string-equal "0" (cadr signals)))
               (set-cdr! signals (cddr signals)))
             ;; Sanity check.  "kill -l" shall have returned just the
             ;; signal names.  Some shells don't, like the one in
             ;; "docker alpine".
             (condition-case nil
                 (let loop ((rest (cdr signals)))
                   (when (pair? rest)
                     (unless (string-match-p
                              (rx bol (+ (any "+-" alnum)) eol)
                              (car rest))
                       (error "invalid signal line"))
                     (loop (cdr rest))))
               (error (set! signals '(0))))
             (let loop ((i 0) (result '()))
               (if (>= i 128)
                   (reverse result)
                   (let ((sig (nth i signals)))
                     (let ((val
                            (cond
                             ;; Some predefined values, which aren't
                             ;; reported sometimes, or would raise problems
                             ;; (all Stopped signals).
                             ((zerop i) 0)
                             ((and (string? sig)
                                   (string-equal sig "HUP")) "Hangup")
                             ((and (string? sig)
                                   (string-equal sig "INT")) "Interrupt")
                             ((and (string? sig)
                                   (string-equal sig "QUIT")) "Quit")
                             ((and (string? sig)
                                   (string-equal sig "STOP"))
                              "Stopped (signal)")
                             ((and (string? sig)
                                   (string-equal sig "TSTP")) "Stopped")
                             ((and (string? sig)
                                   (string-equal sig "TTIN"))
                              "Stopped (tty input)")
                             ((and (string? sig)
                                   (string-equal sig "TTOU"))
                              "Stopped (tty output)")
                             (else
                              (set! res
                                    (if (not (or (not sig) (null? sig)))
                                        ""
                                        (begin
                                          (tramp-send-command
                                           vec
                                           (format
                                            "%s %s %s"
                                            (tramp-get-method-parameter
                                             vec 'tramp-remote-shell)
                                            (string-join
                                             (tramp-get-method-parameter
                                              vec 'tramp-remote-shell-args)
                                             " ")
                                            (tramp-shell-quote-argument
                                             (format "kill -%d $$" i))))
                                          (with-current-buffer
                                              (tramp-get-connection-buffer vec)
                                            (goto-char (point-min))
                                            (buffer-substring
                                             (line-beginning-position)
                                             (line-end-position))))))
                              (if (string-empty-p res)
                                  (format "Signal %d" i)
                                  res)))))
                       (loop (+ i 1) (cons val result)))))))))))

    (define (tramp-sh-handle-process-file program . rest)
      ;; GNU Emacs's `tramp-sh-handle-process-file' (`tramp-sh.el:3237').
      (let ((infile (if (pair? rest) (car rest) #f))
            (destination (if (and (pair? rest) (pair? (cdr rest)))
                             (cadr rest) #f))
            (display (if (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)))
                         (caddr rest) #f))
            (args (if (and (pair? rest) (pair? (cdr rest))
                           (pair? (cddr rest)) (pair? (cdddr rest)))
                      (cdddr rest) '())))
        (tramp-skeleton-process-file program infile destination display args
          (let ((env '()) (uenv '()))
            ;; Compute command.
            (set! command (mapconcat tramp-shell-quote-argument
                                     (cons program args) " "))
            ;; We use as environment the difference to toplevel
            ;; `process-environment'.
            (for-each
             (lambda (elt)
               (or (tramp-local-environment-variable-p elt)
                   (if (string-search "=" elt)
                       (set! env (append env (list elt)))
                       (set! uenv (cons elt uenv)))))
             (*process-environment*))
            (when (*tramp-propagate-emacsclient-tramp*)
              (set! env (setenv-internal
                         env "EMACSCLIENT_TRAMP"
                         (tramp-make-tramp-file-name v 'noloc) 'keep)))
            (set! env (setenv-internal env "INSIDE_EMACS"
                                       (tramp-inside-emacs) 'keep))
            ;; Remove looong environment variables, for example from
            ;; tramp-tests.el.
            (set! env (seq-remove (lambda (x) (length> x 256)) env))
            (when (pair? env)
              (set! command
                    (format
                     "env %s %s"
                     (mapconcat tramp-shell-quote-argument env " ") command)))
            (when (pair? uenv)
              (set! command
                    (format
                     "unset %s && %s"
                     (mapconcat tramp-shell-quote-argument uenv " ") command)))
            (when input (set! command (format "%s <%s" command input)))
            (when stderr (set! command (format "%s 2>%s" command stderr)))

            ;; Send the command.  It might not return in time, so we
            ;; protect it.  Call it in a subshell, in order to preserve
            ;; working directory.
            (condition-case nil
                (dynamic-wind
                  (lambda () #f)
                  (lambda ()
                    (set! ret (tramp-send-command-and-check
                               v (format
                                  "cd %s && %s"
                                  (tramp-shell-quote-argument localname)
                                  command)
                               #t #t #t)))
                  (lambda ()
                    (unless (natnump ret) (set! ret 1))
                    ;; We should add the output anyway.
                    (when outbuf
                      (with-current-buffer outbuf
                        (insert
                         (tramp-get-buffer-string
                          (tramp-get-connection-buffer v))))
                      (when (and display (get-buffer-window outbuf #t))
                        (redisplay)))))
              ;; When the user did interrupt, we should do it also.  We
              ;; use return code -1 as marker.
              (quit
               (kill-buffer (tramp-get-connection-buffer v))
               (set! ret -1))
              ;; Handle errors.
              (error
               (kill-buffer (tramp-get-connection-buffer v))
               (set! ret 1)))

            ;; Handle signals.
            (when (and (*process-file-return-signal-string*)
                       (natnump ret) (>= ret 128))
              (set! ret (nth (- ret 128)
                             (tramp-sh-get-signal-strings v))))))))

    (define-custom *tramp-pipe-stty-settings* "-icanon min 1 time 0"
      "How to prevent blocking read in pipeline processes.
This is used in `make-process' with `connection-type' `pipe'."
      :group 'tramp :version "29.3"
      :type '(choice (const :tag "Use size limit" "-icanon min 1 time 0")
                     (const :tag "Use timeout" "-icanon min 0 time 1")
                     string))

    (define (tramp-sh-handle-make-process . args)
      ;; GNU Emacs's `tramp-sh-handle-make-process' (`tramp-sh.el:2932').
      (if (tramp-direct-async-process-p args)
          (apply tramp-handle-make-process args)
          (tramp-skeleton-make-process args #t #t
            (let* ((program (if (pair? command) (car command) #f))
                   (args (if (pair? command) (cdr command) '()))
                   ;; STDERR can also be a file name.
                   (tmpstderr
                    (and stderr
                         (tramp-unquote-file-local-name
                          (if (string? stderr)
                              stderr (tramp-make-tramp-temp-name v)))))
                   (remote-tmpstderr
                    (and tmpstderr (tramp-make-tramp-file-name v tmpstderr)))
                   ;; When PROGRAM matches "*sh", and the first arg is
                   ;; "-c", it might be that the arguments exceed the
                   ;; command line length.  Therefore, we modify the
                   ;; command.
                   (heredoc (and (not (bufferp stderr))
                                 (string? program)
                                 (string-suffix-p "sh" program)
                                 (= (length args) 2)
                                 (string-equal "-c" (car args))
                                 ;; Don't if there is a quoted string.
                                 (not (string-match-p
                                       (rx (any "'\"")) (cadr args)))
                                 ;; Check, that /dev/tty is usable.
                                 (tramp-get-remote-dev-tty v)))
                   ;; When PROGRAM is nil, we just provide a tty.
                   (args (if (not heredoc) args
                           (begin
                             (let ((i 250))
                               (let loop ()
                                 (when (and (not (length< (cadr args) i))
                                            (string-match " " (cadr args) i))
                                   (set-cdr!
                                    args
                                    (list (replace-match " \\\\\n" #f #f
                                                         (cadr args))))
                                   (set! i (+ i 250))
                                   (loop))))
                             (cdr args))))
                   ;; Use a human-friendly prompt, for example for
                   ;; `shell'.  We discard hops, if existing, that's why
                   ;; we cannot use `file-remote-p'.
                   (prompt (format "PS1=%s %s"
                                   (tramp-make-tramp-file-name v 'noloc)
                                   tramp-initial-end-of-output))
                   ;; We use as environment the difference to toplevel
                   ;; `process-environment'.
                   (env-uenv
                    (let ((env '()) (uenv '()))
                      (for-each
                       (lambda (elt)
                         (or (tramp-local-environment-variable-p elt)
                             (if (string-search "=" elt)
                                 (set! env (append env (list elt)))
                                 (set! uenv (cons elt uenv)))))
                       (cons prompt (*process-environment*)))
                      (cons env uenv)))
                   (env (car env-uenv))
                   (uenv (cdr env-uenv))
                   (env (if (*tramp-propagate-emacsclient-tramp*)
                            (setenv-internal
                             env "EMACSCLIENT_TRAMP"
                             (tramp-make-tramp-file-name v 'noloc) 'keep)
                            env))
                   (env (setenv-internal
                         env "INSIDE_EMACS" (tramp-inside-emacs) 'keep))
                   ;; Environment is too large.  Keep it here.
                   (eenv (and (> (+ (length env)
                                    (apply + (mapcar string-length env)))
                                 2000)
                              env))
                   (env (if (not eenv) env
                            (list (concat
                                   "INSIDE_EMACS="
                                   (getenv-internal "INSIDE_EMACS" env))
                                  (concat "PS1="
                                          (getenv-internal "PS1" env)))))
                   (eenv (setenv-internal eenv "INSIDE_EMACS" #f #f))
                   (eenv (setenv-internal eenv "PS1" #f #f))
                   (vars
                    (let ((vars '()))
                      (for-each
                       (lambda (item)
                         (let* ((parts (string-split item "="))
                                (head (car parts))
                                (tail (string-join (cdr parts) "=")))
                           (set! vars (cons (format "%s %s" head tail) vars))))
                       (reverse eenv))
                      vars))
                   (command
                    (when (string? program)
                      (format "cd %s && %s exec %s %s env %s %s"
                              (tramp-shell-quote-argument localname)
                              (if (pair? uenv)
                                  (format
                                   "unset %s &&"
                                   (mapconcat
                                    tramp-shell-quote-argument uenv " "))
                                  "")
                              (if heredoc
                                  (format "<<'%s'" tramp-end-of-heredoc)
                                  "")
                              (if tmpstderr (format "2>'%s'" tmpstderr) "")
                              (mapconcat tramp-shell-quote-argument env " ")
                              (if heredoc
                                  (format "%s\n(\n%s\n) </dev/tty\n%s"
                                          program (car args)
                                          tramp-end-of-heredoc)
                                  (mapconcat tramp-shell-quote-argument
                                             (cons program args) " ")))))
                   (tramp-process-connection-type
                    (or (not program) (*tramp-process-connection-type*)))
                   (bmp (and (buffer-live-p buffer)
                             (buffer-modified-p buffer)))
                   ;; We do not want to raise an error when `make-process'
                   ;; has been started several times in `eshell' and
                   ;; friends.
                   (saved-current-connection (tramp-current-connection))
                   (p #f))
              (dynamic-wind
                (lambda () (set!tramp-current-connection #f))
                (lambda ()
                  ;; Handle error buffer.
                  (when (bufferp stderr)
                    (unless (tramp-get-remote-mknod-or-mkfifo v)
                      (tramp-error
                       v 'file-error
                       "Stderr buffer `%s' not supported" stderr))
                    (with-current-buffer stderr
                      (set!buffer-read-only stderr #f))
                    (tramp-taint-remote-process-buffer stderr)
                    ;; Create named pipe.
                    (tramp-send-command
                     v (format (tramp-get-remote-mknod-or-mkfifo v)
                               tmpstderr))
                    ;; Create stderr process.
                    (make-process
                     ':name (buffer-name stderr)
                     ':buffer stderr
                     ':command (list "cat" tmpstderr)
                     ':coding coding
                     ':noquery #t
                     ':filter #f
                     ':sentinel ignore
                     ':file-handler #t))

                  (with-tramp-saved-connection-properties
                      v '(" process-name"  " process-buffer")
                    ;; Set the new process properties.
                    (tramp-set-connection-property v " process-name" name)
                    (tramp-set-connection-property v " process-buffer" buffer)
                    (with-current-buffer (tramp-get-connection-buffer v)
                      (dynamic-wind
                        (lambda () #f)
                        (lambda ()
                          (save-excursion
                            (save-restriction
                              ;; Activate narrowing in order to save BUFFER
                              ;; contents.  Clear also the modification
                              ;; time; otherwise we might be interrupted by
                              ;; `verify-visited-file-modtime'.
                              (let ((mark (point-max)))
                              (parameterize
                                  ((*inhibit-read-only* #t)
                                   (*coding-system-for-write*
                                    (if (or (not coding) (symbol? coding))
                                        coding (car coding)))
                                   (*coding-system-for-read*
                                    (if (or (not coding) (symbol? coding))
                                        coding (cdr coding))))
                                (clear-visited-file-modtime)
                                (narrow-to-region (point-max) (point-max))
                                (catch 'suppress
                                  (lambda ()
                                    ;; Set the pid of the remote shell.
                                    ;; This is needed when sending signals
                                    ;; remotely.
                                    (let ((pid
                                           (tramp-send-command-and-read
                                            v "echo $$")))
                                      (set! p (tramp-get-connection-process v))
                                      (process-put p 'remote-pid pid))
                                    (when
                                        (or (not connection-type)
                                            (eq? connection-type 'nil)
                                            (memq connection-type '(pipe))
                                            (tramp-check-remote-uname
                                             v tramp-sunos-unames))
                                      ;; Disable carriage return to newline
                                      ;; translation.  This does not work on
                                      ;; macOS, see Bug#50748.
                                      (tramp-send-command
                                       v (format
                                          "stty %s %s"
                                          (if (tramp-check-remote-uname
                                               v "Darwin")
                                              "" "-icrnl")
                                          (*tramp-pipe-stty-settings*))))
                                    ;; `tramp-maybe-open-connection' and
                                    ;; `tramp-send-command-and-read' could
                                    ;; have trashed the connection buffer.
                                    ;; Remove this.
                                    (widen)
                                    (delete-region mark (point-max))
                                    (narrow-to-region (point-max) (point-max))
                                    ;; Send delayed environment.
                                    (when eenv
                                      (tramp-send-command
                                       v
                                       (format
                                        "while read var val; do export $var=\"$val\"; done <<'%s'\n%s\n%s"
                                        tramp-end-of-heredoc
                                        (string-join vars "\n")
                                        tramp-end-of-heredoc)
                                       #t))
                                    ;; Now do it.
                                    (if command
                                        ;; Send the command.
                                        (tramp-send-command
                                         v command #f #t) ; nooutput
                                        ;; Check, whether a pty is
                                        ;; associated.
                                        (unless (process-get p 'remote-tty)
                                          (tramp-error
                                           v 'file-error
                                           "pty association is not supported for `%s'"
                                           name)))
                                    ;; Set sentinel and filter.
                                    (when sentinel
                                      (set-process-sentinel p sentinel))
                                    (when filter
                                      (set-process-filter p filter))
                                    (process-put p 'remote-command
                                                 orig-command)
                                    ;; Set query flag and process marker for
                                    ;; this process.  We ignore errors,
                                    ;; because the process could have
                                    ;; finished already.
                                    (ignore-errors
                                      (set-process-query-on-exit-flag
                                       p (not noquery))
                                      (set-marker (process-mark p) (point)))
                                    ;; We must flush them here already;
                                    ;; otherwise `delete-file' will fail.
                                    (tramp-flush-connection-property
                                     v " process-name")
                                    (tramp-flush-connection-property
                                     v " process-buffer")
                                    ;; Kill stderr process and delete named
                                    ;; pipe.
                                    (when (bufferp stderr)
                                      (add-function
                                       :after (process-sentinel p)
                                       (lambda (proc msg)
                                         (ignore-errors
                                           (let loop ()
                                             (when (accept-process-output
                                                    (get-buffer-process stderr)
                                                    0 #f #t)
                                               (loop))))
                                         (ignore-errors
                                           (delete-process
                                            (get-buffer-process stderr)))
                                         (ignore-errors
                                           (delete-file remote-tmpstderr)))))
                                    ;; Return process.
                                    p)(lambda args #f)))))))
                        (lambda ()
                          ;; Save exit.
                          (if (string-prefix-p tramp-temp-buffer-name
                                               (buffer-name))
                              (ignore-errors
                                (set-process-buffer p #f)
                                (kill-buffer (current-buffer)))
                              (set-buffer-modified-p bmp)))))))
                (lambda ()
                  (set!tramp-current-connection saved-current-connection)))))))

    (define (tramp-sh-handle-write-region
             start end filename . rest)
      ;; GNU Emacs's `tramp-sh-handle-write-region' (`tramp-sh.el:3398').
      (let ((append (if (pair? rest) (car rest) #f))
            (visit (if (and (pair? rest) (pair? (cdr rest)))
                       (cadr rest) #f))
            (lockname (if (and (pair? rest) (pair? (cdr rest))
                               (pair? (cddr rest)))
                          (caddr rest) #f))
            (mustbenew (if (and (pair? rest) (pair? (cdr rest))
                                (pair? (cddr rest)) (pair? (cdddr rest)))
                           (cadddr rest) #f)))
        (tramp-skeleton-write-region
            start end filename append visit lockname mustbenew
          ;; If `start' is the empty string, it is likely that a temporary
          ;; file is created.  Do it directly.
          (if (and (string? start) (string-empty-p start))
              (tramp-send-command
               v (format "cat <%s >%s"
                         (tramp-get-remote-null-device v)
                         (tramp-shell-quote-argument localname)))

              ;; Short track: if we are on the local host, we can run
              ;; directly.
              (if (and (tramp-local-host-p v)
                       ;; `file-writable-p' calls `file-expand-file-name'.
                       ;; We cannot use `tramp-run-real-handler' therefore.
                       (file-writable-p (file-name-directory localname))
                       (or (file-directory-p localname)
                           (file-writable-p localname)))
                  (call-with-buffer-local
                   'create-lockfiles (not file-locked)
                   (lambda ()
                     (write-region start end localname append
                                   'no-message lockname)))

                  (parameterize
                      ((*temporary-file-directory*
                        tramp-compat-temporary-file-directory))
                    (let* ((modes (tramp-default-file-modes
                                   filename
                                   (and (eq? mustbenew 'excl) 'nofollow)))
                           ;; Write region into a tmp file.
                           (tmpfile (or (tramp-temp-buffer-file-name)
                                        (tramp-compat-make-temp-file
                                         filename))))

                      ;; If `append' is non-nil, we copy the file locally,
                      ;; and let the native `write-region' implementation
                      ;; do the job.
                      (when (and append (file-exists-p filename))
                        (copy-file filename tmpfile 'ok))

                      ;; We say `no-message' here because we don't want
                      ;; the visited file modtime data to be clobbered from
                      ;; the temp file.  We call `set-visited-file-modtime'
                      ;; ourselves later on.  We must ensure that
                      ;; `file-coding-system-alist' matches `tmpfile'.
                      (parameterize
                          ((*file-coding-system-alist*
                            (tramp-find-file-name-coding-system-alist
                             filename tmpfile)))
                        (call-with-buffer-local
                         'create-lockfiles #f
                         (lambda ()
                           (condition-case err
                               (write-region start end tmpfile append
                                             'no-message)
                             ((error quit)
                              (set!tramp-temp-buffer-file-name #f)
                              (delete-file tmpfile)
                              (signal (car err) (cdr err)))))))

                      ;; Now, `last-coding-system-used' has the right
                      ;; value.  Remember it.
                      (set! coding-system-used (*last-coding-system-used*))

                      ;; The permissions of the temporary file should be
                      ;; set.  If FILENAME does not exist (eq modes nil)
                      ;; it has been renamed to the backup file.  This
                      ;; case `save-buffer' handles permissions.  Ensure
                      ;; that it is still readable.
                      (when modes
                        (set-file-modes tmpfile
                                        (logior (if modes modes 0) #o0400)))

                      ;; This is a bit lengthy due to the different
                      ;; methods possible for file transfer.  First, we
                      ;; check whether the method uses an scp program.  If
                      ;; so, we call it.  Otherwise, both encoding and
                      ;; decoding command must be specified.  However, if
                      ;; the method _also_ specifies an encoding function,
                      ;; then that is used for encoding the contents of
                      ;; the tmp file.
                      (let* ((size (file-attribute-size
                                    (file-attributes tmpfile)))
                             (rem-dec (tramp-get-inline-coding
                                       v "remote-decoding" size))
                             (loc-enc (tramp-get-inline-coding
                                       v "local-encoding" size)))
                        (cond
                         ;; `copy-file' handles direct copy and
                         ;; out-of-band methods.
                         ((or (tramp-local-host-p v)
                              (tramp-method-out-of-band-p v size))
                          (if (and (not (string? start))
                                   (= (or end (point-max)) (point-max))
                                   (= (or start (point-min)) (point-min))
                                   (tramp-get-method-parameter
                                    v 'tramp-copy-keep-tmpfile))
                              (begin
                                (set!tramp-temp-buffer-file-name tmpfile)
                                (condition-case err
                                    ;; We keep the local file for
                                    ;; performance reasons, useful for
                                    ;; "rsync".
                                    (copy-file tmpfile filename #t)
                                  ((error quit)
                                   (set!tramp-temp-buffer-file-name #f)
                                   (delete-file tmpfile)
                                   (signal (car err) (cdr err)))))
                              (begin
                                (set!tramp-temp-buffer-file-name #f)
                                ;; Don't rename, in order to keep context
                                ;; in SELinux.
                                (dynamic-wind
                                  (lambda () #f)
                                  (lambda ()
                                    (copy-file tmpfile filename #t))
                                  (lambda ()
                                    (delete-file tmpfile))))))

                         ;; Use inline file transfer.
                         (rem-dec
                          ;; Encode tmpfile.
                          (dynamic-wind
                            (lambda () #f)
                            (lambda ()
                              (with-temp-buffer
                                ;; Use encoding function or command.
                                (with-tramp-progress-reporter
                                    v 3
                                    (format-message
                                     "Encoding local file `%s' using `%s'"
                                     tmpfile loc-enc)
                                  (if (functionp loc-enc)
                                      ;; The following `let' is a workaround
                                      ;; for the base64.el that comes with
                                      ;; pgnus-0.84.
                                      (parameterize
                                          ((*coding-system-for-read* 'binary))
                                        (call-with-buffer-local
                                         'default-directory
                                         tramp-compat-temporary-file-directory
                                         (lambda ()
                                           (insert-file-contents-literally
                                            tmpfile)
                                           (loc-enc (point-min)
                                                    (point-max)))))
                                      (unless (zerop
                                               (tramp-call-local-coding-command
                                                loc-enc tmpfile #t))
                                        (tramp-error
                                         v 'file-error
                                         (concat "Cannot write to `%s', "
                                                 "local encoding command `%s' failed")
                                         filename loc-enc))))

                                ;; Send buffer into remote decoding command
                                ;; which writes to remote file.  Because
                                ;; this happens on the remote host, we
                                ;; cannot use the function.
                                (with-tramp-progress-reporter
                                    v 3
                                    (format-message
                                     "Decoding remote file `%s' using `%s'"
                                     filename rem-dec)
                                  (goto-char (point-max))
                                  (unless (bolp) (insert-newline))
                                  (tramp-barf-unless-okay
                                   v (format
                                      (concat rem-dec " <<'%s'\n%s%s")
                                      (tramp-shell-quote-argument localname)
                                      tramp-end-of-heredoc
                                      (buffer-string)
                                      tramp-end-of-heredoc)
                                   "Couldn't write region to `%s', decode using `%s' failed"
                                   filename rem-dec)
                                  ;; When `file-precious-flag' is set, the
                                  ;; region is written to a temporary file.
                                  ;; Check that the checksum is equal to
                                  ;; that from the local tmpfile.
                                  (when (*file-precious-flag*)
                                    (erase-buffer)
                                    (and
                                     ;; cksum runs locally, if possible.
                                     (zerop (tramp-call-process
                                             v "cksum" tmpfile #t))
                                     ;; cksum runs remotely.
                                     (tramp-send-command-and-check
                                      v (format
                                         "cksum <%s"
                                         (tramp-shell-quote-argument
                                          localname)))
                                     ;; ... they are different.
                                     (not
                                      (string-equal
                                       (buffer-string)
                                       (tramp-get-buffer-string
                                        (tramp-get-buffer v))))
                                     (tramp-error
                                      v 'file-error
                                      (concat "Couldn't write region to `%s',"
                                              " decode using `%s' failed")
                                      filename rem-dec))))))
                            (lambda ()
                              ;; Save exit.
                              (delete-file tmpfile))))

                         ;; That's not expected.
                         (else
                          (tramp-error
                           v 'remote-file-error
                           (concat "Method `%s' should specify both encoding and "
                                   "decoding command or an scp program")
                           method)))))))))))

    ;;------------------------------------------------------------------
    ;; Small remaining handlers (`tramp-sh.el:3237'-`:3306',
    ;; `:3398'-`:3641' and `:3964'-`:3988'), placed before the copy
    ;; cluster for the same append-only reason.
    ;;------------------------------------------------------------------

    (define (tramp-sh-handle-exec-path)
      ;; GNU Emacs's `tramp-sh-handle-exec-path' (`tramp-sh.el:3304').
      (append
       (tramp-get-remote-path
        (tramp-dissect-file-name (default-directory)))
       ;; The equivalent to `exec-directory'.
       (list (tramp-file-local-name
              (expand-file-name (default-directory))))))

    (define (tramp-sh-handle-file-local-copy filename)
      ;; GNU Emacs's `tramp-sh-handle-file-local-copy' (`tramp-sh.el:3311').
      (tramp-skeleton-file-local-copy filename
        (if-let* ((size (file-attribute-size (file-attributes filename))))
            (let ((rem-enc #f) (loc-dec #f))
              (condition-case err
                  (cond
                   ;; Empty file.  Nothing to copy.
                   ((zerop size))

                   ;; `copy-file' handles direct copy and out-of-band methods.
                   ((or (tramp-local-host-p v)
                        (tramp-method-out-of-band-p v size))
                    (copy-file filename tmpfile 'ok-if-already-exists
                               'keep-time))

                   ;; Use inline encoding for file transfer.
                   ((and (let ((r (tramp-get-inline-coding
                                   v "remote-encoding" size)))
                           (set! rem-enc r) r)
                         (let ((r (tramp-get-inline-coding
                                   v "local-decoding" size)))
                           (set! loc-dec r) r))
                    (with-tramp-progress-reporter
                        v 3
                        (format-message
                         "Encoding remote file `%s' with `%s'"
                         filename rem-enc)
                      (tramp-barf-unless-okay
                       v (format rem-enc
                                 (tramp-shell-quote-argument localname))
                       "Encoding remote file failed"))

                    ;; Check error.  `rem-enc' could be a pipe, which
                    ;; doesn't flag the error in the first command.
                    (when (zerop (buffer-size (tramp-get-buffer v)))
                      (tramp-error v 'file-error "Encoding remote file failed"))

                    (with-tramp-progress-reporter
                        v 3
                        (format-message
                         "Decoding local file `%s' with `%s'"
                         tmpfile loc-dec)
                      (if (functionp loc-dec)
                          ;; If local decoding is a function, we call it.
                          ;; We must disable multibyte, because
                          ;; `uudecode-decode-region' doesn't handle it
                          ;; correctly.  Unset `file-name-handler-alist'.
                          (parameterize ((*file-name-handler-alist* '())
                                         (*coding-system-for-write* 'binary))
                            (call-with-buffer-local
                             'default-directory
                             tramp-compat-temporary-file-directory
                             (lambda ()
                               (with-temp-file tmpfile
                                 (insert-buffer-substring
                                  (tramp-get-buffer v))
                                 (loc-dec (point-min) (point-max))))))
                          ;; If tramp-decoding-function is not defined for
                          ;; this method, we invoke tramp-decoding-command
                          ;; instead.
                          (let ((tmpfile2
                                 (tramp-compat-make-temp-file filename)))
                            ;; Unset `file-name-handler-alist'.  Otherwise,
                            ;; epa-file gets confused.
                            (parameterize ((*file-name-handler-alist* '())
                                           (*coding-system-for-write* 'binary))
                              (with-current-buffer (tramp-get-buffer v)
                                (write-region (point-min) (point-max) tmpfile2
                                              #f 'no-message)))
                            (dynamic-wind
                              (lambda () #f)
                              (lambda ()
                                (tramp-call-local-coding-command
                                 loc-dec tmpfile2 tmpfile))
                              (lambda ()
                                (delete-file tmpfile2))))))

                    ;; Set proper permissions.
                    (set-file-modes tmpfile (tramp-default-file-modes filename))
                    ;; Set local user ownership.
                    (tramp-set-file-uid-gid tmpfile))

                   ;; Oops, I don't know what to do.
                   (else
                    (tramp-error
                     v 'remote-file-error
                     "Wrong method specification for `%s'" method)))
                ((error quit)
                 (delete-file tmpfile)
                 (signal (car err) (cdr err)))))

            ;; Impossible to copy.  Trigger `file-missing' error.
            (delete-file tmpfile)
            (set! tmpfile #f))))

    (define (tramp-sh-handle-file-system-info filename)
      ;; GNU Emacs's `tramp-sh-handle-file-system-info' (`tramp-sh.el:3964').
      (ignore-errors
        (with-parsed-tramp-file-name (expand-file-name filename) #f
          (when (tramp-get-remote-df v)
            (tramp-message v 5 "file system info: %s" localname)
            (tramp-send-command
             v (format
                "%s %s"
                (tramp-get-remote-df v)
                (tramp-shell-quote-argument localname)))
            (with-current-buffer (tramp-get-connection-buffer v)
              (goto-char (point-min))
              (forward-line)
              (when (looking-at
                     (rx (? bol "/" (* (not blank)) blank) (* blank)
                         (group (+ digit)) (+ blank)
                         (group (+ digit)) (+ blank)
                         (group (+ digit))))
                (mapcar
                 (lambda (d)
                   (* d (tramp-get-connection-property
                         v "df-blocksize" 0)))
                 (list (string-to-number (match-string 1))
                       ;; The second value is the used size.  We need the
                       ;; free size.
                       (- (string-to-number (match-string 1))
                          (string-to-number (match-string 2)))
                       (string-to-number (match-string 3))))))))))

    ;;------------------------------------------------------------------
    ;; Copy/rename cluster (`tramp-sh.el:2066'-`:2683'), placed after
    ;; the earlier handler slice so the file stays append-only.
    ;;------------------------------------------------------------------

    (define (tramp-sh-handle-copy-file
             filename newname . rest)
      ;; GNU Emacs's `tramp-sh-handle-copy-file' (`tramp-sh.el:2066').
      (let ((ok-if-already-exists (if (pair? rest) (car rest) #f))
            (keep-date (if (and (pair? rest) (pair? (cdr rest)))
                           (cadr rest) #f))
            (preserve-uid-gid (if (and (pair? rest) (pair? (cdr rest))
                                       (pair? (cddr rest)))
                                  (caddr rest) #f))
            (preserve-extended-attributes
             (if (and (pair? rest) (pair? (cdr rest))
                      (pair? (cddr rest)) (pair? (cdddr rest)))
                 (cadddr rest) #f)))
        (set! filename (expand-file-name filename))
        (set! newname (expand-file-name newname))
        (if (or (tramp-tramp-file-p filename)
                (tramp-tramp-file-p newname))
            (tramp-do-copy-or-rename-file
             'copy filename newname ok-if-already-exists keep-date
             preserve-uid-gid preserve-extended-attributes)
            (tramp-run-real-handler
             'copy-file
             (list filename newname ok-if-already-exists keep-date
                   preserve-uid-gid preserve-extended-attributes)))))

    (define (tramp-sh-handle-copy-directory
             dirname newname . rest)
      ;; GNU Emacs's `tramp-sh-handle-copy-directory' (`tramp-sh.el:2082').
      (let ((keep-date (if (pair? rest) (car rest) #f))
            (parents (if (and (pair? rest) (pair? (cdr rest)))
                         (cadr rest) #f))
            (copy-contents (if (and (pair? rest) (pair? (cdr rest))
                                    (pair? (cddr rest)))
                               (caddr rest) #f)))
        (tramp-skeleton-copy-directory
            dirname newname keep-date parents copy-contents
          (let* ((v1 (and (tramp-tramp-file-p dirname)
                          (tramp-dissect-file-name dirname)))
                 (v2 (and (tramp-tramp-file-p newname)
                          (tramp-dissect-file-name newname)))
                 (v (or v1 v2))
                 (target #f))
            (cond
             ((and (copy-directory-create-symlink)
                   (let ((tgt (file-symlink-p dirname)))
                     (set! target tgt) tgt)
                   (tramp-equal-remote dirname newname))
              (make-symbolic-link
               target
               (if (directory-name-p newname)
                   (concat newname (file-name-nondirectory dirname))
                   newname)
               #t))

             ;; Shortcut: if method, host, user are the same for both
             ;; files, we invoke `cp' on the remote host directly.
             ((and (not copy-contents)
                   (tramp-equal-remote dirname newname))
              (when (and (file-directory-p newname)
                         (not (directory-name-p newname)))
                (tramp-error v 'file-already-exists newname))
              (set! dirname (directory-file-name (expand-file-name dirname)))
              (set! newname (directory-file-name (expand-file-name newname)))
              (tramp-do-copy-or-rename-file-directly
               'copy dirname newname
               'ok-if-already-exists keep-date 'preserve-uid-gid))

             ;; scp or rsync DTRT.
             ((and (not copy-contents)
                   (tramp-get-method-parameter v 'tramp-copy-recursive)
                   (or (and (not v1) (tramp-method-out-of-band-p v2 0))
                       (and (not v2) (tramp-method-out-of-band-p v1 0))
                       (and v1 v2
                            (tramp-method-out-of-band-p v1 0)
                            (tramp-method-out-of-band-p v2 0)
                            (string-equal
                             (tramp-file-name-method v1)
                             (tramp-file-name-method v2)))))
              (when (and (file-directory-p newname)
                         (not (directory-name-p newname)))
                (tramp-error v 'file-already-exists newname))
              (set! dirname (directory-file-name (expand-file-name dirname)))
              (set! newname (directory-file-name (expand-file-name newname)))
              (when (and (file-directory-p newname)
                         (not (string-equal (file-name-nondirectory dirname)
                                            (file-name-nondirectory newname))))
                (set! newname
                      (expand-file-name (file-name-nondirectory dirname) newname)))
              (unless (file-directory-p (file-name-directory newname))
                (make-directory (file-name-directory newname) parents))
              (tramp-do-copy-or-rename-file-out-of-band
               'copy dirname newname 'ok-if-already-exists keep-date))

             ;; We must do it file-wise.
             (else
              (tramp-run-real-handler
               'copy-directory
               (list dirname newname keep-date parents copy-contents))))))))

    (define (tramp-sh-handle-rename-file
             filename newname . rest)
      ;; GNU Emacs's `tramp-sh-handle-rename-file' (`tramp-sh.el:2149').
      (let ((ok-if-already-exists (if (pair? rest) (car rest) #f)))
        (set! filename (expand-file-name filename))
        (set! newname (expand-file-name newname))
        (if (or (tramp-tramp-file-p filename)
                (tramp-tramp-file-p newname))
            (tramp-do-copy-or-rename-file
             'rename filename newname ok-if-already-exists
             'keep-time 'preserve-uid-gid)
            (tramp-run-real-handler
             'rename-file (list filename newname ok-if-already-exists)))))

    (define (tramp-do-copy-or-rename-file
             op filename newname . rest)
      ;; GNU Emacs's `tramp-do-copy-or-rename-file' (`tramp-sh.el:2165').
      (let ((ok-if-already-exists (if (pair? rest) (car rest) #f))
            (keep-date (if (and (pair? rest) (pair? (cdr rest)))
                           (cadr rest) #f))
            (preserve-uid-gid (if (and (pair? rest) (pair? (cdr rest))
                                       (pair? (cddr rest)))
                                  (caddr rest) #f))
            (preserve-extended-attributes
             (if (and (pair? rest) (pair? (cdr rest))
                      (pair? (cddr rest)) (pair? (cdddr rest)))
                 (cadddr rest) #f)))
        (unless (memq op '(copy rename))
          (error "Unknown operation `~a', must be `copy' or `rename" op))
        (if (and (file-directory-p filename)
                 (not (tramp-equal-remote filename newname)))
            (begin
              (copy-directory filename newname keep-date #t)
              (when (eq? op 'rename)
                (delete-directory filename 'recursive)))
            (if (file-symlink-p filename)
                (begin
                  (make-symbolic-link
                   (file-symlink-p filename) newname ok-if-already-exists)
                  (when (eq? op 'rename) (delete-file filename)))
                (let ((t1 (tramp-tramp-file-p filename))
                      (t2 (tramp-tramp-file-p newname))
                      (length (or (file-attribute-size
                                   (file-attributes (file-truename filename)))
                                  0))
                      (file-times (file-attribute-modification-time
                                   (file-attributes filename)))
                      (file-modes (tramp-default-file-modes filename))
                      (msg-operation (if (eq? op 'copy) "Copying" "Renaming"))
                      (copy-keep-date #f))
                  (with-parsed-tramp-file-name (if t1 filename newname) #f
                    (tramp-barf-if-file-missing v filename
                      (when (and (not ok-if-already-exists)
                                 (file-exists-p newname))
                        (tramp-error v 'file-already-exists newname))
                      (when (and (file-directory-p newname)
                                 (not (directory-name-p newname)))
                        (tramp-error v 'file-error
                                     "File is a directory %s" newname))
                      (with-tramp-progress-reporter
                          v 0 (format "%s %s to %s"
                                      msg-operation filename newname)
                        (cond
                         ;; Both are Tramp files.
                         ((and t1 t2)
                          (with-parsed-tramp-file-name filename v1
                            (with-parsed-tramp-file-name newname v2
                              (cond
                               ;; Shortcut: if method, host, user are the
                               ;; same for both files, we invoke `cp' or
                               ;; `mv' on the remote host directly.
                               ((tramp-equal-remote filename newname)
                                (set! copy-keep-date
                                      (or (eq? op 'rename) keep-date
                                          preserve-uid-gid))
                                (tramp-do-copy-or-rename-file-directly
                                 op filename newname
                                 ok-if-already-exists keep-date
                                 preserve-uid-gid))
                               ;; Try out-of-band operation.
                               ((and
                                 (tramp-method-out-of-band-p v1 length)
                                 (tramp-method-out-of-band-p v2 length))
                                (set! copy-keep-date
                                      (tramp-get-method-parameter
                                       v 'tramp-copy-keep-date))
                                (tramp-do-copy-or-rename-file-out-of-band
                                 op filename newname ok-if-already-exists
                                 keep-date))
                               ;; No shortcut was possible.  So we copy the
                               ;; file first.  If the operation was `rename',
                               ;; we go back and delete the original file (if
                               ;; the copy was successful).
                               (else
                                (tramp-do-copy-or-rename-file-via-buffer
                                 op filename newname ok-if-already-exists
                                 keep-date))))))
                         ;; One file is a Tramp file, the other one is local.
                         ((or t1 t2)
                          (cond
                           ;; Fast track on local machine.
                           ((tramp-local-host-p v)
                            (set! copy-keep-date
                                  (or (eq? op 'rename) keep-date
                                      preserve-uid-gid))
                            (tramp-do-copy-or-rename-file-directly
                             op filename newname ok-if-already-exists
                             keep-date preserve-uid-gid))
                           ;; If the Tramp file has an out-of-band method,
                           ;; the corresponding copy-program can be invoked.
                           ((tramp-method-out-of-band-p v length)
                            (set! copy-keep-date
                                  (tramp-get-method-parameter
                                   v 'tramp-copy-keep-date))
                            (tramp-do-copy-or-rename-file-out-of-band
                             op filename newname ok-if-already-exists
                             keep-date))
                           ;; Use the inline method via a Tramp buffer.
                           (else
                            (tramp-do-copy-or-rename-file-via-buffer
                             op filename newname ok-if-already-exists
                             keep-date))))
                         (else
                          ;; One of them must be a Tramp file.
                          (error "Tramp implementation says this cannot happen")))
                        ;; In case of `rename', we must flush the cache of
                        ;; the source file.
                        (when (and t1 (eq? op 'rename))
                          (with-parsed-tramp-file-name filename v1
                            (tramp-flush-file-properties v1 v1-localname)))
                        ;; NEWNAME has wrong cached values.
                        (when t2
                          (with-parsed-tramp-file-name newname v2
                            (tramp-flush-file-properties v2 v2-localname)))
                        ;; Handle `preserve-extended-attributes'.  We ignore
                        ;; possible errors.
                        (let ((attributes
                               (and preserve-extended-attributes
                                    (file-extended-attributes filename))))
                          (when attributes
                            (ignore-errors
                              (set-file-extended-attributes newname attributes))))
                        ;; KEEP-DATE handling.
                        (when (and keep-date (not copy-keep-date))
                          (set-file-times
                           newname file-times
                           (if (not ok-if-already-exists) 'nofollow #f)))
                        ;; Set the mode.
                        (unless (and keep-date copy-keep-date)
                          (set-file-modes newname file-modes))))))))))

    (define (tramp-do-copy-or-rename-file-via-buffer
             op filename newname ok-if-already-exists keep-date)
      ;; GNU Emacs's `tramp-do-copy-or-rename-file-via-buffer'
      ;; (`tramp-sh.el:2316').
      (abort-if-file-too-large
       (file-attribute-size (file-attributes (file-truename filename)))
       (symbol-name op) filename)
      ;; No unibyte buffers here, so `set-buffer-multibyte nil' is not
      ;; carried.  `jka-compr-inhibit' and `epa-file-handler' are not
      ;; ported; the handler-list dance is kept in shape.
      (parameterize ((*coding-system-for-read* 'binary)
                     (*coding-system-for-write* 'binary)
                     (*inhibit-file-name-operation* 'write-region)
                     (*inhibit-file-name-handlers*
                      (cons 'epa-file-handler
                            (delq 'tramp-file-name-handler
                                  (*inhibit-file-name-handlers*)))))
        (with-temp-file newname
          (insert-file-contents-literally filename)))
      ;; If the operation was `rename', delete the original file.
      (unless (eq? op 'copy) (delete-file filename)))

    (define (tramp-do-copy-or-rename-file-directly
             op filename newname ok-if-already-exists keep-date preserve-uid-gid)
      ;; GNU Emacs's `tramp-do-copy-or-rename-file-directly' (`tramp-sh.el:2348').
      (let ((t1 (tramp-tramp-file-p filename))
            (t2 (tramp-tramp-file-p newname)))
        (with-parsed-tramp-file-name (if t1 filename newname) #f
          (let* ((cmd (cond ((and (eq? op 'copy)
                                  (or keep-date preserve-uid-gid))
                             "cp -f -p")
                            ((eq? op 'copy) "cp -f")
                            ((eq? op 'rename) "mv -f")
                            (else
                             (tramp-error
                              v 'remote-file-error
                              "Unknown operation `%s', must be `copy' or `rename'"
                              op))))
                 (localname1 (tramp-file-local-name filename))
                 (localname2 (tramp-file-local-name newname))
                 (prefix (file-remote-p (if t1 filename newname)))
                 (cmd-result #f))
            (when (and (eq? op 'copy) (file-directory-p filename))
              (set! cmd (concat cmd " -R")))
            (cond
             ;; Both files are on a remote host, with same user.
             ((and t1 t2)
              (set! cmd-result
                    (tramp-send-command-and-check
                     v (format "%s %s %s" cmd
                               (tramp-shell-quote-argument localname1)
                               (tramp-shell-quote-argument localname2))))
              (with-current-buffer (tramp-get-buffer v)
                (goto-char (point-min))
                (unless
                    (or
                     (and keep-date
                          ;; Mask cp -f error.
                          (search-forward-regexp
                           (*tramp-operation-not-permitted-regexp*) #f #t))
                     cmd-result)
                  (tramp-error-with-buffer
                   #f v 'file-error
                   "Copying directly failed, see buffer `%s' for details"
                   (buffer-name)))
                #f))
             ;; We are on the local host.
             ((or t1 t2)
              (cond
               ;; We can do it directly.
               ((parameterize ((*file-name-handler-alist* '()))
                  (and (file-readable-p localname1)
                       ;; No sticky bit when renaming.
                       (or (eq? op 'copy)
                           (zerop
                            (logand
                             (file-modes (file-name-directory localname1))
                             #o1000)))
                       (file-writable-p (file-name-directory localname2))
                       (or (file-directory-p localname2)
                           (file-writable-p localname2))))
                (if (eq? op 'copy)
                    (copy-file
                     localname1 localname2 ok-if-already-exists
                     keep-date preserve-uid-gid)
                    (tramp-run-real-handler
                     'rename-file
                     (list localname1 localname2 ok-if-already-exists))))
               ;; We can do it directly with `tramp-send-command'
               ((and (file-readable-p (concat prefix localname1))
                     (file-writable-p
                      (file-name-directory (concat prefix localname2)))
                     (or (file-directory-p (concat prefix localname2))
                         (file-writable-p (concat prefix localname2))))
                (with-parsed-tramp-file-name prefix #f
                  (tramp-flush-file-properties v localname2))
                (tramp-do-copy-or-rename-file-directly
                 op (concat prefix localname1) (concat prefix localname2)
                 ok-if-already-exists keep-date preserve-uid-gid)
                ;; We must change the ownership to the local user.
                (tramp-set-file-uid-gid
                 (concat prefix localname2)
                 (tramp-get-local-uid 'integer)
                 (tramp-get-local-gid 'integer)))
               ;; We need a temporary file in between.
               (else
                ;; Create the temporary file.
                (let ((tmpfile (tramp-compat-make-temp-file localname1)))
                  (dynamic-wind
                    (lambda () #f)
                    (lambda ()
                      (cond
                       (t1
                        (tramp-barf-unless-okay
                         v (format
                            "%s %s %s" cmd
                            (tramp-shell-quote-argument localname1)
                            (tramp-shell-quote-argument tmpfile))
                         "Copying directly failed, see buffer `%s' for details"
                         (tramp-get-buffer v))
                        ;; We must change the ownership as remote user.
                        (set-file-modes (concat prefix tmpfile) #o0777)
                        (tramp-set-file-uid-gid
                         (concat prefix tmpfile)
                         (tramp-get-local-uid 'integer)
                         (tramp-get-local-gid 'integer)))
                       (t2
                        (if (eq? op 'copy)
                            (copy-file
                             localname1 tmpfile #t keep-date preserve-uid-gid)
                            (tramp-run-real-handler
                             'rename-file (list localname1 tmpfile #t)))
                        ;; We must change the ownership as local user.
                        (set-file-modes tmpfile #o0777)
                        (tramp-set-file-uid-gid
                         tmpfile
                         (tramp-get-remote-uid v 'integer)
                         (tramp-get-remote-gid v 'integer))))
                      ;; Move the temporary file to its destination.
                      (cond
                       (t2
                        (tramp-barf-unless-okay
                         v (format
                            "cp -f -p %s %s"
                            (tramp-shell-quote-argument tmpfile)
                            (tramp-shell-quote-argument localname2))
                         "Copying directly failed, see buffer `%s' for details"
                         (tramp-get-buffer v)))
                       (t1
                        (tramp-run-real-handler
                         'rename-file
                         (list tmpfile localname2 ok-if-already-exists)))))
                    (lambda ()
                      ;; Save exit.
                      (ignore-errors (delete-file tmpfile)))))))))))))

    (define (tramp-do-copy-or-rename-file-out-of-band
             op filename newname ok-if-already-exists keep-date)
      ;; GNU Emacs's `tramp-do-copy-or-rename-file-out-of-band'
      ;; (`tramp-sh.el:2494').
      (let* ((v1 (and (tramp-tramp-file-p filename)
                      (tramp-dissect-file-name filename)))
             (v2 (and (tramp-tramp-file-p newname)
                      (tramp-dissect-file-name newname)))
             (v (or v1 v2))
             (copy-program #f) (copy-args #f) (copy-env #f) (listener #f)
             (spec #f) (options #f) (source #f) (target #f)
             (remote-copy-program #f) (remote-copy-args #f) (p #f))
        (if (and v1 v2 (string-empty-p (tramp-scp-direct-remote-copying v1 v2)))
            ;; Both are Tramp files.  We cannot use direct remote copying.
            (let* ((dir-flag (file-directory-p filename))
                   (tmpfile (tramp-compat-make-temp-file
                             (tramp-file-name-localname v1) dir-flag)))
              (if dir-flag
                  (set! tmpfile
                        (expand-file-name
                         (file-name-nondirectory newname) tmpfile)))
              (dynamic-wind
                (lambda () #f)
                (lambda ()
                  (tramp-do-copy-or-rename-file-out-of-band
                   op filename tmpfile ok-if-already-exists keep-date)
                  (tramp-do-copy-or-rename-file-out-of-band
                   'rename tmpfile newname ok-if-already-exists keep-date))
                (lambda ()
                  ;; Save exit.
                  (ignore-errors
                    (if dir-flag
                        (delete-directory
                         (expand-file-name ".." tmpfile) 'recursive)
                        (delete-file tmpfile))))))
            ;; Check which ones of source and target are Tramp files.
            (begin
              (set! source
                    ((if (and (string-equal (tramp-file-name-method v) "rsync")
                              (file-directory-p filename)
                              (not (file-exists-p newname)))
                         file-name-as-directory
                         identity)
                     (if v1
                         (tramp-make-copy-file-name v1)
                         (file-name-unquote filename))))
              (set! target
                    (if v2
                        (tramp-make-copy-file-name v2)
                        (file-name-unquote newname)))
              ;; Check for listener port.
              (when (tramp-get-method-parameter v 'tramp-remote-copy-args)
                (set! listener (number-to-string (+ 50000 (random 10000))))
                (let loop ()
                  (when (zerop (tramp-call-process
                                v "nc" #f #f #f "-z"
                                (tramp-file-name-host v) listener))
                    (set! listener
                          (number-to-string (+ 50000 (random 10000))))
                    (loop))))
              ;; Compose copy command.
              (set! options
                    (format-spec
                     (tramp-ssh-or-plink-options v)
                     (format-spec-make
                      #\t (tramp-get-connection-property
                           (tramp-get-connection-process v) "temp-file" ""))))
              (set! spec
                    (list
                     ;; "%h" and "%u" do not happen in `tramp-copy-args'
                     ;; of `scp', so it is safe to use `v'.
                     #\h (or (tramp-file-name-host v) "")
                     #\u (or (tramp-file-name-user v)
                             ;; There might be an interactive setting.
                             (tramp-get-connection-property v "login-as")
                             "")
                     ;; For direct remote copying, the port must be the
                     ;; same for source and target.
                     #\p (or (tramp-file-name-port v) "")
                     #\r listener #\c options #\k (if keep-date " " "")
                     #\n (concat "2>" (tramp-get-remote-null-device v))
                     #\w (tramp-ssh-setenv-term v)
                     #\x (tramp-scp-strict-file-name-checking v)
                     #\y (tramp-scp-force-scp-protocol v)
                     #\z (tramp-scp-direct-remote-copying v1 v2)))
              (set! copy-program
                    (tramp-get-method-parameter v 'tramp-copy-program))
              (set! copy-args
                    ;; " " has either been a replacement of "%k" (when
                    ;; KEEP-DATE argument is non-nil), or a replacement for
                    ;; the whole keep-date sublist.
                    (delete " " (apply tramp-expand-args v 'tramp-copy-args
                                       (cons #f spec))))
              ;; `tramp-ssh-controlmaster-options' is a string instead
              ;; of a list.  Unflatten it.
              (set! copy-args
                    (flatten-tree
                     (mapcar
                      (lambda (x) (if (string-search " " x)
                                      (string-split x) x))
                      copy-args)))
              (set! copy-env
                    (apply tramp-expand-args v 'tramp-copy-env
                           (cons #f spec)))
              (set! remote-copy-program
                    (tramp-get-method-parameter v 'tramp-remote-copy-program))
              (set! remote-copy-args
                    (apply tramp-expand-args v 'tramp-remote-copy-args
                           (cons #f spec)))
              ;; Check for local copy program.
              (unless (executable-find copy-program)
                (tramp-error
                 v 'remote-file-error
                 "Cannot find local copy program: %s" copy-program))
              ;; Install listener on the remote side.  The prompt must be
              ;; consumed later on, when the process does not listen anymore.
              (when remote-copy-program
                (unless (with-tramp-connection-property
                            v (concat "remote-copy-program-"
                                      remote-copy-program)
                          (tramp-find-executable
                           v remote-copy-program (tramp-get-remote-path v)))
                  (tramp-error
                   v 'remote-file-error
                   "Cannot find remote listener: %s" remote-copy-program))
                (set! remote-copy-program
                      (string-join
                       (append
                        (list remote-copy-program) remote-copy-args
                        (list (if v1 (concat "<" source) (concat ">" target))
                              "&"))
                       " "))
                (tramp-send-command v remote-copy-program)
                (with-timeout
                    (60 (tramp-error
                         v 'remote-file-error
                         "Listener process not running on remote host: `%s'"
                         remote-copy-program))
                  (tramp-send-command
                   v (format "netstat -l | grep -q :%s" listener))
                  (let loop ()
                    (when (not (tramp-send-command-and-check v #f))
                      (tramp-send-command
                       v (format "netstat -l | grep -q :%s" listener))
                      (loop)))))
              (with-temp-buffer
                (dynamic-wind
                  (lambda () #f)
                  (lambda ()
                    (with-tramp-saved-connection-properties
                        v '(" process-name" " process-buffer")
                      ;; The default directory must be remote.
                      (call-with-buffer-local
                       'default-directory
                       (file-name-directory (if v1 filename newname))
                       (lambda ()
                         (let ((*process-environment*
                                (copy-sequence (*process-environment*))))
                           ;; Set the transfer process properties.
                           (tramp-set-connection-property
                            v " process-name" (buffer-name (current-buffer)))
                           (tramp-set-connection-property
                            v " process-buffer" (current-buffer))
                           (when copy-env
                             (tramp-message
                              v 6 "%s=\"%s\""
                              (car copy-env) (string-join (cdr copy-env) " "))
                             (setenv (car copy-env)
                                     (string-join (cdr copy-env) " ")))
                           (set!
                            copy-args
                            (append
                             copy-args
                             (if remote-copy-program
                                 (list (if v1 (concat ">" target)
                                           (concat "<" source)))
                                 (list source target))))
                           ;; Use an asynchronous process.  By this,
                           ;; password can be handled.
                           (set! p
                                 (apply
                                  tramp-start-process v
                                  (tramp-get-connection-name v)
                                  (tramp-get-connection-buffer v)
                                  copy-program copy-args))
                           ;; We must adapt `tramp-local-end-of-line' for
                           ;; sending the password.  Also, we indicate that
                           ;; perhaps several password prompts might appear.
                           (parameterize
                               ((*tramp-local-end-of-line*
                                 (*tramp-rsh-end-of-line*))
                                (*tramp-password-prompt-not-unique*
                                 (and v1 v2)))
                             (tramp-process-actions
                              p v #f tramp-actions-copy-out-of-band)))))))
                  (lambda ()
                    ;; Clear the remote prompt.
                    (when (and remote-copy-program
                               (not (tramp-send-command-and-check v #f)))
                      ;; Houston, we have a problem!  Likely, the listener
                      ;; is still running, so let's clear everything (but
                      ;; the cached password).
                      ((*tramp-cleanup-connection-function*)
                       v 'keep-debug 'keep-password)))))))
        ;; If the operation was `rename', delete the original file.
        (unless (eq? op 'copy)
          (if (file-regular-p filename)
              (delete-file filename)
              (delete-directory filename 'recursive)))))

    ;;------------------------------------------------------------------
    ;; File notification (`tramp-sh.el:3765'-`:3962')
    ;;------------------------------------------------------------------

    (define (tramp-sh-handle-file-notify-add-watch file-name flags callback)
      ;; GNU Emacs's `tramp-sh-handle-file-notify-add-watch'
      ;; (`tramp-sh.el:3765').
      (set! file-name (expand-file-name file-name))
      (with-parsed-tramp-file-name file-name #f
        (call-with-buffer-local
         'default-directory (file-name-directory file-name)
         (lambda ()
           (parameterize
               ((*process-environment*
                 (cons "GIO_USE_FILE_MONITOR=help" (*process-environment*))))
             (let ((command #f) (events #f) (filter #f) (p #f) (sequence #f))
               (cond
                ;; "inotifywait".
                ((let ((c (tramp-get-remote-inotifywait v)))
                   (set! command c) c)
                 (set! filter tramp-sh-inotifywait-process-filter)
                 (set! events
                       (cond
                        ((and (memq 'change flags)
                              (memq 'attribute-change flags))
                         (concat "create,modify,move,moved_from,moved_to,move_self,"
                                 "delete,delete_self,attrib"))
                        ((memq 'change flags)
                         (concat "create,modify,move,moved_from,moved_to,move_self,"
                                 "delete,delete_self"))
                        ((memq 'attribute-change flags) "attrib")))
                 (set! events (concat events ",ignored,unmount"))
                 ;; "-P" has been added to version 3.21.
                 (set! sequence
                       (list command
                             (if (tramp-remote-inotifywait-with-P v)
                                 "-mqP" "-mq")
                             "-e" events "--format=%c %e %f" localname))
                 ;; Make events a list of symbols.
                 (set! events
                       (mapcar
                        (lambda (x)
                          (intern-soft (string-replace "_" "-" x)))
                        (string-split events "," 'omit))))
                ;; "gio monitor".
                ((let ((c (tramp-get-remote-gio-monitor v)))
                   (set! command c) c)
                 (set! filter tramp-sh-gio-monitor-process-filter)
                 (set! events
                       (cond
                        ((and (memq 'change flags)
                              (memq 'attribute-change flags))
                         '(created changed changes-done-hint moved deleted
                                   attribute-changed unmounted))
                        ((memq 'change flags)
                         '(created changed changes-done-hint moved deleted
                                   unmounted))
                        ((memq 'attribute-change flags)
                         '(attribute-changed unmounted))))
                 (set! sequence (list command "monitor" localname)))
                ;; None.
                (else
                 (tramp-error
                  v 'file-notify-error
                  "No file notification program found on %s"
                  (file-remote-p file-name))))
               ;; Start process.
               (set! p (apply
                        start-file-process
                        (file-name-nondirectory command)
                        (generate-new-buffer
                         (format " *%s*" (file-name-nondirectory command)))
                        sequence))
               ;; Return the process object as watch-descriptor.
               (if (not (processp p))
                   (tramp-error
                    v 'file-notify-error
                    "`%s' failed to start on remote host"
                    (string-join sequence " "))
                   (begin
                     ;; Needed for process filter.
                     (process-put p 'tramp-events events)
                     (process-put p 'tramp-watch-name localname)
                     (set-process-filter p filter)
                     (set-process-sentinel p tramp-file-notify-process-sentinel)
                     (tramp-post-process-creation p v)
                     ;; There might be an error if the monitor is not
                     ;; supported.  Give the filter a chance to read the
                     ;; output.
                     (let loop ()
                       (when (tramp-accept-process-output p) (loop)))
                     (unless (process-live-p p)
                       (tramp-error
                        p 'file-notify-error
                        "Monitoring not supported for `%s'" file-name))
                     p))))))))

    (define (tramp-sh-gio-monitor-process-filter proc string)
      ;; GNU Emacs's `tramp-sh-gio-monitor-process-filter'
      ;; (`tramp-sh.el:3834').
      (let ((events (process-get proc 'tramp-events))
            (rest-string (process-get proc 'tramp-rest-string))
            (pos #f))
        (when rest-string
          (tramp-message proc 10 "Previous string:\n%s" rest-string))
        (tramp-message proc 6 "%S\n%s" proc string)
        (set! string
              (thread-last
                  (concat rest-string string)
                (string-replace "attributes changed" "attribute-changed")
                (string-replace "changes done" "changes-done-hint")
                (string-replace "renamed to" "moved")))

        (catch 'doesnt-work
          (lambda ()
            ;; https://bugs.launchpad.net/bugs/1742946
            (when (string-match-p
                   (rx (| "Monitoring not supported"
                          "No locations given"
                          "Unable to find default local file monitor type"))
                   string)
              (delete-process proc)
              (throw 'doesnt-work #f))

            ;; Determine monitor name.
            (unless (tramp-connection-property-p proc "file-monitor")
              (tramp-set-connection-property
               proc "file-monitor"
               (cond
                ;; We have seen this on cygwin gio and on emba.  Let's
                ;; make some assumptions.
                ((string-match
                  "Can't find module 'help' specified in GIO_USE_FILE_MONITOR"
                  string)
                 (set! pos (match-end 0))
                 (cond
                  ((getenv "EMACS_EMBA_CI") 'GInotifyFileMonitor)
                  ((eq? system-type 'cygwin) 'GPollFileMonitor)
                  (else #f)))
                ;; TODO: What happens, if several monitor names are
                ;; reported?
                ((string-match
                  (rx "Supported arguments for "
                      "GIO_USE_FILE_MONITOR environment variable:\n"
                      (* blank) (group (+ alpha)) " - 20")
                  string)
                 (set! pos (match-end 0))
                 (intern
                  (format "G%sFileMonitor"
                          (capitalize (match-string 1 string)))))
                (else (set! pos (length string)) #f)))
              (set! string (substring string pos)))

            ;; Delete empty lines.
            (set! string (string-replace "\n\n" "\n" string))

            (let loop ()
              (when (string-match
                     (rx
                      bol (+ (not ":")) ":" blank
                      (group (+ (not ":"))) ":" blank
                      (group (regexp (regexp-opt tramp-gio-events)))
                      (? blank (group (+ (not (any "\r\n:"))))) eol)
                     string)
                (let* ((file (match-string 1 string))
                       (file1 (match-string 3 string))
                       (object
                        (list
                         proc
                         (list
                          (intern-soft (match-string 2 string)))
                         file file1)))
                  (set! string (replace-match "" #f #f string))
                  ;; Add an Emacs event now.
                  (when (member (caadr object) events)
                    (tramp-compat-funcall
                     (if (fboundp 'insert-special-event)
                         'insert-special-event
                         (lookup-key *special-event-map*
                                     (vector 'file-notify)))
                     (list 'file-notify object file-notify-callback))))
                (loop)))

            ;; Save rest of the string.
            (let loop ()
              (when (string-match (rx bol "\n") string)
                (set! string (replace-match "" #f #f string))
                (loop)))
            (when (string-empty-p string) (set! string #f))
            (when string
              (tramp-message proc 10 "Rest string:\n%s" string))
            (process-put proc 'tramp-rest-string string))
          (lambda args #f))))

    (define (tramp-sh-inotifywait-process-filter proc string)
      ;; GNU Emacs's `tramp-sh-inotifywait-process-filter'
      ;; (`tramp-sh.el:3934').
      (let ((events (process-get proc 'tramp-events)))
        (tramp-message proc 6 "%S\n%s" proc string)
        (for-each
         (lambda (line)
           ;; Check, whether there is a problem.
           (unless (string-match
                    (rx bol (group (+ (not blank))) (+ blank)
                        (group (+ (not blank)))
                        (? (+ blank) (group (+ (not (any "\r\n"))))))
                    line)
             (tramp-error proc 'file-notify-error line))

           (let ((object
                  (list
                   proc
                   (mapcar
                    (lambda (x)
                      (intern-soft
                       (string-replace "_" "-" (downcase x))))
                    (string-split (match-string 2 line) "," 'omit))
                   (or (match-string 3 line)
                       (file-name-nondirectory
                        (process-get proc 'tramp-watch-name)))
                   ;; Older inotifywait versions print "%c" here.  This is
                   ;; converted to "0".
                   (string-to-number (match-string 1 line) 16))))
             ;; Add an Emacs event now.
             (when (member (caadr object) events)
               (tramp-compat-funcall
                (if (fboundp 'insert-special-event)
                    'insert-special-event
                    (lookup-key *special-event-map* (vector 'file-notify)))
                (list 'file-notify object file-notify-callback)))))
         (string-split string (rx (+ (any "\r\n"))) 'omit))))

    ;;------------------------------------------------------------------
    ;; VC file name handler (`tramp-sh.el:3732'-`:3763')
    ;;------------------------------------------------------------------

    (define *tramp-vc-registered-file-names* (make-parameter #f))
    ;; ^ GNU Emacs's `tramp-vc-registered-file-names' (`tramp-sh.el:3637'),
    ;;   let-bound in `tramp-sh-handle-vc-registered'; a parameter here.

    (define (tramp-sh-handle-vc-registered file)
      "Like `vc-registered' for Tramp files."
      ;; GNU Emacs's `tramp-sh-handle-vc-registered' (`tramp-sh.el:3643').
      ;; The first pass runs `vc-registered' with
      ;; `tramp-vc-file-name-handler' active so the file-existence checks
      ;; it makes are collected without running a remote command.  One
      ;; bundled script then fills the file-property cache, and the
      ;; second pass runs for real against that cache.
      (if (pair? (*vc-handled-backends*))
          (let* ((revert-in-progress (*revert-buffer-in-progress*))
               (inhibit-msg (or revert-in-progress (*inhibit-message*)))
               (temp-message (if revert-in-progress #f "")))
          (parameterize ((*inhibit-message* inhibit-msg))
            (with-temp-message temp-message
              (with-parsed-tramp-file-name file #f
                (with-tramp-progress-reporter
                    v 3 (format-message "Checking `vc-registered' for %s"
                                        file)
                  (parameterize ((*tramp-vc-registered-file-names* '())
                                 (*remote-file-name-inhibit-cache*
                                  (current-time))
                                 (*file-name-handler-alist*
                                  (list (cons tramp-file-name-regexp
                                              tramp-vc-file-name-handler))))
                    ;; Collect only file names which need an operation.
                    ;; Emacs's `tramp-run-real-handler' sets
                    ;; `inhibit-file-name-operation' to `vc-registered',
                    ;; so the handler is suppressed for the `vc-registered'
                    ;; call itself and not for the inner checks.
                    (tramp-with-demoted-errors
                        v "Error in 1st pass of `vc-registered': %s"
                      (parameterize ((*inhibit-file-name-operation*
                                      'vc-registered)
                                     (*inhibit-file-name-handlers*
                                      (list tramp-vc-file-name-handler)))
                        (vc-registered file)))
                    (tramp-message v 10 "\n%s"
                                   (*tramp-vc-registered-file-names*))
                    ;; Send one command to fill the cache.
                    (%tramp-bundle-read-file-names
                     v (*tramp-vc-registered-file-names*)))
                  ;; Second run.  The existence checks now come from the
                  ;; cache; `process-file-side-effects' is not carried.
                  (let ((backends (list-copy (*vc-handled-backends*))))
                    ;; Bzr is not ported: always reduce it away.
                    (set! backends (delq 'Bzr backends))
                    (when (memq 'Git backends)
                      (unless (with-tramp-connection-property
                                  v "vc-git-program"
                                (tramp-find-executable
                                 v (*vc-git-program*)
                                 (tramp-get-remote-path v)))
                        (set! backends (delq 'Git backends))))
                    (when (memq 'Hg backends)
                      (unless (with-tramp-connection-property
                                  v "vc-hg-program"
                                (tramp-find-executable
                                 v (*vc-hg-program*)
                                 (tramp-get-remote-path v)))
                        (set! backends (delq 'Hg backends))))
                    (parameterize ((*vc-handled-backends* backends)
                                   (*remote-file-name-inhibit-cache* #f)
                                   (*inhibit-file-name-operation*
                                    'vc-registered)
                                   (*inhibit-file-name-handlers*
                                    (list tramp-file-name-handler
                                          tramp-completion-file-name-handler
                                          tramp-autoload-file-name-handler
                                          tramp-vc-file-name-handler)))
                      (tramp-with-demoted-errors
                          v "Error in 2nd pass of `vc-registered': %s"
                        (vc-registered file))))))))) #f))

    (tramp-register-operation-function! 'vc-registered vc-registered)

    (define (tramp-vc-file-name-handler operation . args)
      ;; GNU Emacs's `tramp-vc-file-name-handler' (`tramp-sh.el:3732').
      (save-match-data
        (let ((filename
               (tramp-replace-environment-variables
                (apply tramp-file-name-for-operation operation args))))
          (if (and (tramp-tramp-file-p filename)
                   (%assq operation tramp-sh-file-name-handler-alist))
              (let ((fn (%assq operation tramp-sh-file-name-handler-alist)))
                (with-parsed-tramp-file-name filename #f
                  (cond
                   ;; That's what we want: file names, for which checks are
                   ;; applied.  We assume that VC uses only
                   ;; `file-exists-p', `file-readable-p' and
                   ;; `file-directory-p' checks; otherwise we must extend
                   ;; the list.
                   ((memq operation
                          '(file-exists-p file-readable-p file-directory-p))
                    (let ((names (*tramp-vc-registered-file-names*)))
                      (unless (member localname (or names '()))
                        (*tramp-vc-registered-file-names*
                         (append (or names '()) (list localname)))))
                    #f)
                   ;; `process-file' and `start-file-process' shall be
                   ;; ignored.
                   ((eq? operation 'process-file) 0)
                   ((eq? operation 'start-file-process) #f)
                   ;; Tramp file name handlers like `expand-file-name'.
                   ;; They must still work.
                   (else (save-match-data
                           (apply (%tramp-sh-handler-function (cdr fn))
                                  args))))))
              (tramp-run-real-handler operation args)))))

    ;;------------------------------------------------------------------
    ;; Handler dispatch (`tramp-sh.el:3708'-`:3765')
    ;;------------------------------------------------------------------

    (define %tramp-sh-module #f)
    (define %tramp-sh-fn-cache '())

    (define (%tramp-sh-module-get)
      (or %tramp-sh-module
          (begin
            (set! %tramp-sh-module (resolve-module '(schemacs net tramp-sh)))
            %tramp-sh-module)))

    (define (%tramp-sh-resolve-handler symbol)
      ;; Emacs's handler alist stores symbols resolved through the
      ;; function obarray.  Here a handler is either imported into this
      ;; library or lives in `(schemacs net tramp)', so resolve through
      ;; both modules and cache the answer.
      (let ((cell (%assq symbol %tramp-sh-fn-cache)))
        (if cell
            (cdr cell)
            (let ((proc
                   (let loop ((modules
                               (list (%tramp-sh-module-get)
                                     (resolve-module '(schemacs net tramp)))))
                     (if (not (pair? modules))
                         #f
                         (let ((value
                                (guard (err (else #f))
                                  (module-ref (car modules) symbol))))
                           (if (procedure? value)
                               value
                               (loop (cdr modules))))))))
              (set! %tramp-sh-fn-cache
                    (cons (cons symbol proc) %tramp-sh-fn-cache))
              proc))))

    (define (%tramp-sh-handler-function symbol)
      (let ((proc (%tramp-sh-resolve-handler symbol)))
        (if proc
            proc
            (error "tramp-sh handler `~a' is not ported" symbol))))

    (define (tramp-sh-file-name-handler operation . args)
      ;; GNU Emacs's `tramp-sh-file-name-handler' (`tramp-sh.el:3710').
      (let ((fn (and (symbol? operation)
                     (%assq operation tramp-sh-file-name-handler-alist))))
        (if fn
            (let ((result
                   (save-match-data
                     (apply (%tramp-sh-handler-function (cdr fn)) args))))
              (set!tramp-debug-message-fnh-function (cdr fn))
              result)
            (let ((result (tramp-run-real-handler operation args)))
              (set!tramp-debug-message-fnh-function operation)
              result))))

    (define (tramp-sh-file-name-handler-p vec)
      ;; GNU Emacs's `tramp-sh-file-name-handler-p' (`tramp-sh.el:3720').
      (and (%assoc (tramp-file-name-method vec) tramp-methods)
           (eq? (tramp-find-foreign-file-name-handler vec)
                tramp-sh-file-name-handler)))

    ;; This must be the last entry, because `identity' always matches
    ;; (`tramp-sh.el:3728').
    (tramp-register-backend-file-name-handler-alist!
     tramp-sh-file-name-handler tramp-sh-file-name-handler-alist)
    (tramp--with-startup
     (lambda ()
       (tramp-register-foreign-file-name-handler
        identity tramp-sh-file-name-handler 'append)))
    (*tramp-sh-file-name-handler-p-function*
     tramp-sh-file-name-handler-p)

))
