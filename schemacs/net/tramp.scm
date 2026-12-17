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
  ;;   * `tramp-register-file-name-handlers` and
  ;;     `tramp-cleanup-all-buffers` are seams until the file name
  ;;     handler and tramp-cmds sections are ported.
  ;;   * `make-symbol` is `gensym`; `buffer-undo-list` is
  ;;     `buffer-disable-undo`.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) while)
    (only (schemacs custom) define-custom defgroup custom-initialize-default)
    (only (schemacs core gv) setf)
    (only (schemacs core subr-x) and-let* if-let* thread-last)
    (only (schemacs core rx) rx rx-to-string)
    (only (schemacs startup) system-type)
    (only (schemacs fns)
          concat %length mapcar nth %assq %assoc rassq length>
          %substring substring-no-properties string-equal symbol-name
          string-search)
    (only (schemacs subr)
          last ignore-errors error-message-string user-error
          string-prefix-p string-suffix-p replace-regexp-in-string
          with-temp-buffer add-to-list alist-get)
    (only (schemacs data) natnump string-to-number stringp)
    (only (schemacs editfns)
          format format-message message system-name user-login-name
          buffer-string *inhibit-message* propertize)
    (only (schemacs buffer)
          current-buffer get-buffer get-buffer-create bufferp
          buffer-live-p buffer-local-value set-buffer-local-value!
          set!buffer-default-directory call-with-buffer-local
          with-current-buffer default-directory)
    (only (schemacs files)
          expand-file-name file-local-name file-name-quote file-name-unquote
          file-name-quoted-p executable-find
          write-region kill-buffer)
    (only (schemacs fileio) directory-file-name file-name-absolute-p)
    (only (schemacs files-x)
          hack-connection-local-variables
          hack-connection-local-variables-apply
          connection-local-criteria-for-default-directory
          connection-local-variables-alist)
    (only (schemacs format-spec) format-spec format-spec-make)
    (only (schemacs symbol-props) get put)
    (only (schemacs env) getenv)
    (only (schemacs search) string-match-p string-match match-string
          replace-match save-match-data)
    (only (schemacs process) processp get-process get-buffer-process
          process-get)
    (only (schemacs dispnew) noninteractive)
    (only (schemacs simple) buffer-disable-undo string-empty-p
          *non-essential*)
    (only (schemacs minibuffer) *minibuffer-completing-file-name*)
    (only (schemacs international mule-conf)
          *password-word-equivalents* *password-colon-equivalents*)
    (only (schemacs net tramp-compat)
          tramp-compat-funcall tramp-compat-password-colon-equivalents
          tramp-temp-name-prefix tramp-unload-hook)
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
          tramp-user-error tramp-error tramp-message)
    (only (schemacs net tramp-cache)
          tramp-cache-undefined
          tramp-connection-property-p tramp-get-connection-property
          tramp-set-connection-property
          *tramp-make-tramp-file-name-function*
          *tramp-file-local-name-function*
          *tramp-get-method-parameter-function*))

  (export *tramp-backup-directory-alist* *tramp-auto-save-directory*
          *tramp-encoding-shell* *tramp-encoding-command-switch*
          *tramp-encoding-command-interactive* tramp-mode tramp-system-name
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
          *tramp-propagate-emacsclient-tramp*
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
          set!tramp-current-connection tramp-inhibit-progress-reporter
          *tramp-file-name-unify-function* *tramp-dissect-file-name-function*
          *tramp-tramp-file-p-function* *tramp-get-default-directory-function*
          *tramp-file-name-equal-p-function*
          *tramp-get-connection-buffer-function* *tramp-get-buffer-string-function*
          tramp-register-file-name-handlers
          *tramp-register-file-name-handlers-function*
          *tramp-cleanup-all-buffers-function*
          tramp--with-startup-hooks
          *tramp-multi-hop-p-function* tramp-multi-hop-p
          *tramp-add-hops-function* tramp-add-hops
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
          tramp-drop-volume-letter tramp-format-spec)

  (begin

    ;;------------------------------------------------------------------
    ;; Startup scheduling (`tramp--with-startup')
    ;;------------------------------------------------------------------

    (define tramp--with-startup-hooks '())
    ;; ^ Forms to be executed at the end of tramp.el.  Emacs adds a
    ;;   closure to `tramp--startup-hook'; this library runs the list
    ;;   at the bottom of the file.

    (define (tramp--with-startup thunk)
      "Schedule THUNK to be executed at the end of tramp.el."
      (set! tramp--with-startup-hooks
            (cons thunk tramp--with-startup-hooks)))

    ;;------------------------------------------------------------------
    ;; User Customizable Internal Variables
    ;;------------------------------------------------------------------

    (defgroup tramp ()
      "Edit remote files with a combination of ssh, scp, etc."
      :group 'files
      :group 'comm
      :version "22.1"
      :link '(info-link :tag "Tramp manual" "(tramp) Top"))

    (define tramp-mode #t)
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

    (define *tramp-multi-hop-p-function*
      (make-parameter
       (lambda (vec)
         (and (tramp-get-method-parameter vec 'tramp-login-args) #t))))
    ;; ^ `tramp-multi-hop-p' (`tramp.el:5323') is defined in the file
    ;;   name handler section; this default is its `tramp-login-args'
    ;;   test until that section is ported (the hook and
    ;;   `tramp-sh-file-name-handler-p' arms are pending).

    (define (tramp-multi-hop-p vec)
      "Whether the method of VEC is capable of multi-hops."
      ((*tramp-multi-hop-p-function*) vec))

    (define *tramp-add-hops-function*
      (make-parameter (lambda (vec) #f)))
    ;; ^ `tramp-add-hops' (`tramp.el:5330'): pending the file name
    ;;   handler section.

    (define (tramp-add-hops vec)
      "Add ad-hoc proxy definitions to `tramp-default-proxies-alist'."
      ((*tramp-add-hops-function*) vec))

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
      (and tramp-mode (stringp name)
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
                            (%assq method tramp-methods))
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

    ;; The startup hooks run at the very end of the library, as
    ;; `tramp--startup-hook` does in Emacs.
    (for-each (lambda (hook) (hook))
              (reverse tramp--with-startup-hooks))))
