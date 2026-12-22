;; Tests for `(schemacs net tramp)': GNU Emacs's `lisp/net/tramp.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch -l /tmp/em-tramp1.el').

(import (scheme base) (scheme write)
        (only (guile) usleep call-with-output-file mkdir sort getpid
              module-set! module-ref resolve-module catch throw)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (srfi srfi-13) string-contains)
        (only (oop goops) make)
        (only (schemacs dispnew) current-display)
        (only (schemacs test-display) <test-display>)
        (only (schemacs frame) new-frame *current-frame*)
        (only (schemacs buffer) allocate-buffer set-buffer current-buffer
              default-directory
              set!buffer-default-directory set-buffer-local-value!
              get-buffer-create set!buffer-file-name buffer-file-name
              *current-buffer* with-current-buffer erase-buffer)
        (only (schemacs simple) *non-essential*)
        (only (schemacs fileio) *file-name-handler-alist*
              visited-file-modtime set-visited-file-modtime file-exists-p)
        (only (schemacs files) make-temp-file delete-file expand-file-name
              *temporary-file-directory*)
        (only (schemacs fileio) set-file-modes)
        (only (schemacs subr) with-temp-buffer error-message-string
              condition-case)
        (only (schemacs timefns) time-equal-p)
        (only (schemacs diredc) file-attributes
              file-attribute-modification-time)
        (only (schemacs env) *process-environment*)
        (only (schemacs custom) custom-variable-p)
        (only (schemacs hook-table) hook-name-bound? hook-name-value)
        (only (schemacs diredc) file-name-all-completions)
        (only (schemacs minibuf) *completion-regexp-list*)
        (only (schemacs auth-source) *auth-sources*)
        (only (schemacs env) getenv)
        (only (schemacs textprop) get-text-property)
        (only (schemacs net tramp-message) tramp-error tramp-null-hop)
        (only (schemacs keyboard) timer-check!)
        (only (schemacs net tramp)
              *tramp-syntax* tramp-syntax-values tramp-prefix-format
              tramp-prefix-regexp tramp-method-regexp
              tramp-file-name-structure tramp-file-name-regexp
              tramp-tramp-file-p tramp-dissect-file-name
              tramp-make-tramp-file-name tramp-file-local-name
              tramp-buffer-name tramp-completion-make-tramp-file-name
              tramp-file-name-method tramp-file-name-user
              tramp-file-name-domain tramp-file-name-host
              tramp-file-name-port tramp-file-name-localname
              tramp-file-name-hop tramp-format-spec
              *tramp-default-method* *tramp-default-user*
              *tramp-default-host* *tramp-default-method-alist*
              *tramp-default-user-alist* *tramp-default-host-alist*
              *tramp-default-proxies-alist* *tramp-show-ad-hoc-proxies*
              *tramp-save-ad-hoc-proxies* tramp-multi-hop-p-hook
              tramp-multi-hop-p tramp-add-hops
              tramp-compute-multi-hops tramp-expand-args
              tramp-extra-expand-args tramp-get-connection-buffer
              *tramp-cleanup-connection-function*
              tramp-post-process-creation
              tramp-tainted-remote-process-buffers
              tramp-taint-remote-process-buffer
              tramp-delete-tainted-remote-process-buffer-function
              tramp-direct-async-process tramp-direct-async-process-p
              tramp-handle-make-symbolic-link tramp-handle-memory-info
              tramp-handle-process-attributes
              tramp-find-method tramp-find-user tramp-find-host tramp-echo-mark tramp-echo-mark-marker
              tramp-temp-buffer-file-name set!tramp-temp-buffer-file-name
              *tramp-ignored-file-name-regexp* tramp-set-syntax
              tramp-get-completion-function tramp-set-completion-function
              tramp-replace-environment-variables tramp-default-file-modes
              tramp-file-name-for-operation tramp-run-real-handler
              tramp-exists-file-name-handler tramp-connectable-p
              tramp-command-completion-p
              tramp-foreign-file-name-handler-alist
              tramp-file-name-handler tramp-unload-file-name-handlers
              tramp-register-file-name-handlers
              *tramp-mode* without-remote-files
              with-parsed-tramp-file-name
              with-tramp-timeout with-tramp-progress-reporter
              tramp-completion-handle-expand-file-name
              tramp-completion-handle-file-directory-p
              tramp-completion-handle-file-exists-p
              *tramp-fnac-add-trailing-slash*
              tramp-completion-handle-file-name-all-completions
              tramp-completion-handle-file-name-completion
              tramp-completion-dissect-file-name
              tramp-get-completion-methods tramp-get-completion-user-host
              tramp-completion-handle-file-name-directory
              tramp-completion-handle-file-name-nondirectory
              tramp-parse-default-user-host *tramp-completion-use-auth-sources*
              tramp-parse-auth-sources tramp-parse-rhosts tramp-parse-hosts
              tramp-parse-shosts tramp-parse-sconfig
              tramp-parse-shostkeys tramp-parse-sknownhosts
              tramp-parse-putty tramp-parse-netrc
              tramp-parse-passwd-group tramp-parse-etc-group-group
              *tramp-tolerate-tilde* *tramp-sh-file-name-handler-p-function*
              tramp-sh-file-name-handler-p
              tramp-skeleton-expand-file-name tramp-skeleton-make-process
              *tramp-use-file-attributes* tramp-handle-file-local-copy-hook
              tramp-handle-write-region-hook
              tramp-handle-directory-file-name
              tramp-handle-file-name-directory
              tramp-handle-file-name-nondirectory
              tramp-handle-file-name-as-directory
              tramp-handle-file-directory-p
              tramp-handle-file-selinux-context
              tramp-handle-file-remote-p
              tramp-equal-remote tramp-mode-string-to-int
              *tramp-allow-unsafe-temporary-files*
              tramp-shell-quote-argument *tramp-send-command-function*
              tramp-ps-time tramp-process-attributes-ps-args
              tramp-process-attributes-ps-format
              tramp-get-process-attributes
              tramp-handle-shell-command tramp-handle-start-file-process
              tramp-handle-substitute-in-file-name
              tramp-time-dont-know tramp-time-doesnt-exist tramp-defined-time
              tramp-handle-set-visited-file-modtime
              tramp-handle-verify-visited-file-modtime tramp-time-diff
              tramp-stat-marker tramp-stat-quoted-marker tramp-gio-events
              tramp-handle-file-notify-add-watch
              tramp-handle-file-notify-valid-p
              tramp-file-notify-process-sentinel tramp-directory-watched
              tramp-handle-file-remote-p
              tramp-register-action-function!
              tramp-action-ignore-message tramp-action-login
              tramp-action-password tramp-action-otp-password
              tramp-action-fingerprint tramp-action-succeed
              tramp-action-permission-denied tramp-action-yesno
              tramp-action-yn tramp-action-terminal
              tramp-action-show-message tramp-action-confirm-message
              tramp-action-show-and-confirm-message
              tramp-action-process-alive tramp-action-out-of-band
              tramp-process-one-action tramp-process-actions
              with-tramp-locked-connection tramp-accept-process-output
              tramp-search-regexp tramp-check-for-regexp
              tramp-wait-for-regexp tramp-send-string
              tramp-process-sentinel tramp-get-inode tramp-get-device
              tramp-read-passwd tramp-read-passwd-without-cache
              tramp-clear-passwd tramp-password-save-function
              *tramp-process-action-regexp* *tramp-use-fingerprint*
              *tramp-login-prompt-regexp* *tramp-password-prompt-regexp*
              *tramp-otp-password-prompt-regexp* *tramp-terminal-type*
              *tramp-password-prompt-not-unique*
              tramp-handle-file-notify-rm-watch
              tramp-file-mode-type-map tramp-file-mode-permissions
              tramp-file-mode-from-int tramp-set-file-uid-gid
              tramp-get-local-uid tramp-get-local-gid
              tramp-get-local-locale tramp-convert-file-attributes
              tramp-read-id-output tramp-delete-temp-file-function
              tramp-subst-strs-in-string
              tramp-handle-temporary-file-directory
              tramp-handle-make-nearby-temp-file
              tramp-initial-end-of-output with-tramp-local-environment
              tramp-start-process tramp-call-process
              tramp-call-process-region tramp-process-lines
              tramp-process-running-p tramp-get-remote-null-device
              tramp-local-environment-variable-p
              *tramp-remote-process-environment*
              tramp-handle-make-process
              tramp-lock-file-info-regexp
              tramp-handle-make-lock-file-name
              tramp-signal-process *tramp-send-command-and-check-function*
              tramp-handle-make-auto-save-file-name)
        (only (schemacs net tramp-cache) tramp-flush-connection-property
              tramp-flush-connection-properties
              tramp-set-connection-property tramp-get-connection-property)
        (only (schemacs process) make-process process-get process-put
              process-query-on-exit-flag process-command delete-process
              processp accept-process-output process-live-p
              process-status process-exit-status)
        (only (schemacs fns) concat nth)
        (only (schemacs search) string-match match-string)
        (only (schemacs filelock) *create-lockfiles*)
        (only (schemacs files) *remote-file-name-inhibit-locks*)
        (only (schemacs format-spec) format-spec-make)
        (only (schemacs editfns) *inhibit-message* user-login-name
              user-uid group-gid group-name
              insert goto-char point point-min point-max eobp buffer-string
              widen)
        (only (schemacs password-cache) *read-passwd-function* *password-cache*)
        (only (schemacs command) *read-string-function*)
        (only (schemacs eval) debug-ignored-errors))

(test-begin "schemacs_net_tramp")

(let ((b (allocate-buffer)))
  (set-buffer b)

  (test-equal "tramp-tramp-file-p answers like Emacs"
    '(#t #t #t #t #f #f #f #f)
    (map tramp-tramp-file-p
         '("/ssh:user@host:/tmp/x" "/ssh:host:/tmp/x"
           "/ssh:user@host#2222:/x" "/ssh:user@host:/tmp/http://x"
           "/tmp/x" "/:x" "/c:x" "")))

  (test-equal "default syntax values"
    '(default (default simplified separate))
    (list (*tramp-syntax*) (tramp-syntax-values)))

  (test-equal "default prefix and method regexps"
    '("/" "\\`/" "-\\|[[:alnum:]]\\{2,\\}")
    (list tramp-prefix-format tramp-prefix-regexp tramp-method-regexp))

  (test-equal "file-name-structure match groups are 5 6 7 8 1"
    '(5 6 7 8 1)
    (cdr tramp-file-name-structure))

  (define (dissect-fields name)
    (let ((v (tramp-dissect-file-name name 't)))
      (list (tramp-file-name-method v) (tramp-file-name-user v)
            (tramp-file-name-domain v) (tramp-file-name-host v)
            (tramp-file-name-port v) (tramp-file-name-localname v)
            (tramp-file-name-hop v))))

  (test-equal "dissect user@host"
    '("ssh" "user" #f "host" #f "/tmp/x" #f)
    (dissect-fields "/ssh:user@host:/tmp/x"))

  (test-equal "dissect host#port"
    '("ssh" "user" #f "host" "2222" "/tmp/x" #f)
    (dissect-fields "/ssh:user@host#2222:/tmp/x"))

  (test-equal "dissect user%domain@ipv6#port"
    '("ssh" "user" "dom" "::1" "123" "/tmp/x" #f)
    (dissect-fields "/ssh:user%dom@[::1]#123:/tmp/x"))

  (test-equal "dissect root and empty localname"
    '(("ssh" "user" #f "host" #f "/" #f)
      ("ssh" "user" #f "host" #f "" #f))
    (list (dissect-fields "/ssh:user@host:/")
          (dissect-fields "/ssh:user@host:")))

  (test-equal "make-tramp-file-name round trips"
    '("/ssh:user@host:/tmp/x" "/ssh:host:/tmp/x" "/ssh:user@host:")
    (map (lambda (name)
           (tramp-make-tramp-file-name (tramp-dissect-file-name name 't)))
         '("/ssh:user@host:/tmp/x" "/ssh:host:/tmp/x" "/ssh:user@host:")))

  (test-equal "tramp-file-local-name"
    '("/tmp/x" "/tmp/x" "/a/b:c")
    (map tramp-file-local-name
         '("/ssh:user@host:/tmp/x" "/tmp/x" "/ssh:host:/a/b:c")))

  (test-equal "tramp-buffer-name"
    '("*tramp/ssh user@host*" "*tramp/ssh host*"
      "*tramp/ssh user%dom@host#22*")
    (map (lambda (n) (tramp-buffer-name (tramp-dissect-file-name n 't)))
         '("/ssh:user@host:/tmp/x" "/ssh:host:/tmp/x"
           "/ssh:user%dom@host#22:/x")))

  (test-equal "tramp-completion-make-tramp-file-name"
    '("/ssh:user@host:/tmp/x" "/ssh:host:" "/ssh:user@host#22:"
      "/ssh:[::ffff:1.2.3.4]:")
    (map (lambda (args) (apply tramp-completion-make-tramp-file-name args))
         '(("ssh" "user" "host" "/tmp/x") ("ssh" #f "host" "")
           ("ssh" "user" "host#22" "") ("ssh" #f "::ffff:1.2.3.4" ""))))

  (test-equal "tramp-format-spec"
    '("host@user" "hostuser" "a%b" "x%hy" "host%u")
    (map (lambda (s)
           (tramp-format-spec s (format-spec-make #\h "host" #\u "user")))
         '("%h@%u" "%h%u" "a%%b" "x%hy" "%h%%u")))

  (test-equal "find-method/user/host use the default options"
    '("scp" "bob" "myhost")
    (parameterize ((*tramp-default-method* "scp")
                   (*tramp-default-user* "bob")
                   (*tramp-default-host* "myhost"))
      (list (tramp-find-method #f "alice" "h")
            (tramp-find-user "m" #f "h")
            (tramp-find-host "m" "alice" #f))))

  (test-equal "find-method/user/host use the alists first"
    '("from-alist" "user-alist" "host-alist")
    (parameterize ((*tramp-default-method* "m")
                   (*tramp-default-user* "u")
                   (*tramp-default-host* "h")
                   (*tramp-default-method-alist* '(("^h$" "^alice$" "from-alist")))
                   (*tramp-default-user-alist* '(("^m$" "^h$" "user-alist")))
                   (*tramp-default-host-alist* '(("^m$" "^alice$" "host-alist"))))
      (list (tramp-find-method #f "alice" "h")
            (tramp-find-user "m" #f "h")
            (tramp-find-host "m" "alice" #f))))

  (test-equal "tramp-echo-mark is the marker and backspaces"
    (list "_echo" 5 (concat "_echo" (make-string 5 (integer->char 8))))
    (list tramp-echo-mark-marker 5 tramp-echo-mark))

  (test-equal "tramp-temp-buffer-file-name is a buffer-local accessor"
    '(#f "x" #f)
    (let ((before (tramp-temp-buffer-file-name)))
      (set!tramp-temp-buffer-file-name "x")
      (let ((during (tramp-temp-buffer-file-name)))
        (set!tramp-temp-buffer-file-name #f)
        (list before during (tramp-temp-buffer-file-name))))))

(let ((b (allocate-buffer)))
  (set-buffer b)

  (test-equal "with-parsed-tramp-file-name binds all components"
    '(("ssh" "user" #f "host" #f "/tmp/x" #f)
      ("ssh" "host" "/tmp/x")
      ("ssh" "user" #f "host" #f "/tmp/x" #f))
    (parameterize ((*non-essential* #t))
      (list (with-parsed-tramp-file-name "/ssh:user@host:/tmp/x" #f
              (list method user domain host port localname hop))
            (with-parsed-tramp-file-name "/ssh:user@host:/tmp/x" f
              (list f-method f-host f-localname))
            (with-parsed-tramp-file-name "/ssh:user@host:/tmp/x" f
              (list f-method f-user f-domain f-host f-port f-localname f-hop)))))

  (test-equal "tramp-file-name-for-operation classifies operations"
    '("/ssh:u@h:/x" "/ssh:u@h:/dir/" "/ssh:u@h:/x" "/ssh:u@h:/x"
      "/ssh:u@h:/x" "/tmp" #f)
    (list (tramp-file-name-for-operation 'file-exists-p "/ssh:u@h:/x")
          (tramp-file-name-for-operation 'expand-file-name "rel"
                                         "/ssh:u@h:/dir/")
          (tramp-file-name-for-operation 'make-symbolic-link "foo"
                                         "/ssh:u@h:/x")
          (tramp-file-name-for-operation 'write-region #f #f
                                         "/ssh:u@h:/x")
          (tramp-file-name-for-operation 'copy-file "/local"
                                         "/ssh:u@h:/x")
          (tramp-file-name-for-operation 'file-name-all-completions
                                         "f" "/tmp")
          (tramp-file-name-for-operation 'make-auto-save-file-name)))

  (test-equal "tramp-run-real-handler runs the real file primitive"
    #t
    (tramp-run-real-handler 'file-exists-p (list "/etc/passwd")))

  (test-equal "tramp-exists-file-name-handler sees a wired operation"
    #t
    (tramp-exists-file-name-handler 'abbreviate-file-name "/tmp"))

  (test-equal "tramp-set-completion-function filters entries"
    (list 3 4 "testmethod" 3)
    (list (length (tramp-get-completion-function "testmethod"))
          (begin
            (tramp-set-completion-function
             "testmethod" (list (list (lambda (f) 'x) "testmethod")))
            (length (tramp-get-completion-function "testmethod")))
          (nth 1 (nth 3 (tramp-get-completion-function "testmethod")))
          (begin
            (tramp-set-completion-function
             "testmethod"
             (list (list (lambda (f) 'x) "/definitely/missing")))
            (length (tramp-get-completion-function "testmethod")))))

  (test-equal "tramp-replace-environment-variables"
    (list (concat (getenv "HOME") "/foo") "$NO_SUCH_VAR_XYZ/foo")
    (list (tramp-replace-environment-variables "$HOME/foo")
          (tramp-replace-environment-variables "$NO_SUCH_VAR_XYZ/foo")))

  (test-equal "tramp-default-file-modes falls back to 0666"
    (list 420 420)
    (list (tramp-default-file-modes "/etc/passwd")
          (tramp-default-file-modes "/no/such/file")))

  (test-equal "tramp-connectable-p obeys non-essential"
    (list #t #f)
    (list (parameterize ((*non-essential* #f))
            (tramp-connectable-p "/ssh:u@h:/x"))
          (parameterize ((*non-essential* #t))
            (tramp-connectable-p "/ssh:u@h:/x"))))

  (test-equal "tramp-command-completion-p checks default-directory"
    '(#t #f)
    (let ((old (default-directory)))
      (set!buffer-default-directory b "/ssh:u@h:/tmp/")
      (let ((remote (tramp-command-completion-p 'x b)))
        (set!buffer-default-directory b old)
        (list remote (tramp-command-completion-p 'x b)))))

  (test-equal "without-remote-files hides handlers temporarily"
    (list 0 #f 2 #t)
    (let ((inside-count
           (without-remote-files
             (list (length (*file-name-handler-alist*)) (*tramp-mode*)))))
      (list (car inside-count) (cadr inside-count)
            (length (*file-name-handler-alist*)) (*tramp-mode*))))

  (test-equal "with-tramp-timeout requires a positive integer timeout"
    (list 7 9 8)
    (list
     (let ((timeout 0.05))
       (with-tramp-timeout (timeout 'timed-out) 7))
     (let ((timeout 0))
       (with-tramp-timeout (timeout 'timed-out) 9))
     (let ((timeout #f))
       (with-tramp-timeout (timeout 'timed-out) 8))))

  (test-equal "with-tramp-progress-reporter returns body value"
    (list 11 12)
    (list
     (parameterize ((*inhibit-message* #t))
       (with-tramp-progress-reporter #f 1 "msg" 11))
     (parameterize ((*inhibit-message* #t))
       (with-tramp-progress-reporter #f 1 "msg" 12))))

  (test-equal "tramp-file-name-handler calls the foreign handler"
    '(handled file-exists-p "/ssh:u@h:/x")
    (let ((old tramp-foreign-file-name-handler-alist))
      (set! tramp-foreign-file-name-handler-alist
            (list (cons (lambda (vec) #t)
                        (lambda (operation . args)
                          (cons 'handled (cons operation args))))))
      (let ((result
             (parameterize ((*non-essential* #t))
               (tramp-file-name-handler
                'file-exists-p "/ssh:u@h:/x"))))
        (set! tramp-foreign-file-name-handler-alist old)
        result))))


;;--------------------------------------------------------------------
;; Completion handlers and parsers (`tramp.el:2981')
;;--------------------------------------------------------------------

(let ((b (allocate-buffer)))
  (set-buffer b)

  (define (dissect-completion name)
    (map (lambda (v) (list (tramp-file-name-method v)
                           (tramp-file-name-user v)
                           (tramp-file-name-host v)
                           (tramp-file-name-localname v)))
         (tramp-completion-dissect-file-name name)))

  ;; Emacs 31.1's answers for the same names (except `/ssh:host#22', which
  ;; in the Emacs 32 source this port follows is only a host completion:
  ;; its user regexp excludes `#').
  (test-equal "tramp-completion-dissect-file-name matches Emacs"
    '( (("x" #f #f #f))
       (("ssh" #f #f #f))
       (("ssh" "" #f #f) ("ssh" #f "" #f))
       (("ssh" "user" #f #f) ("ssh" #f "user" #f))
       (("ssh" "user@" #f #f) ("ssh" "user" "" #f))
       (("ssh" "host" #f #f) ("ssh" #f "host" #f))
       (("ssh" "user@host" #f #f) ("ssh" "user" "host" #f))
       ()
       ()
       (("ssh" #f "host#22" #f))
       (("ssh" #f "::1" #f))
       () )
    (map dissect-completion
         '("/x" "/ssh" "/ssh:" "/ssh:user" "/ssh:user@" "/ssh:host"
           "/ssh:user@host" "/ssh:user@host:" "/ssh:user@host:/x"
           "/ssh:host#22" "/ssh:[::1" "/ssh:user@[::1]")))

  (test-equal "tramp-completion-handle-file-name-directory"
    '("/ssh:host:/" "/ssh:" "/" "/")
    (list (tramp-completion-handle-file-name-directory "/ssh:host:/x")
          (tramp-completion-handle-file-name-directory "/ssh:")
          (tramp-completion-handle-file-name-directory "/")
          (tramp-completion-handle-file-name-directory "/ssh")))

  (test-equal "tramp-completion-handle-file-name-nondirectory"
    "bar"
    (let ((tm (resolve-module '(schemacs net tramp)))
          (old-methods (module-ref (resolve-module '(schemacs net tramp))
                                   'tramp-methods)))
      (module-set! tm 'tramp-methods
                   (list (list "ssh" (list 'tramp-login-program "ssh"))))
      (let ((result (tramp-completion-handle-file-name-nondirectory
                     "/ssh:host:/tmp/foo/bar")))
        (module-set! tm 'tramp-methods old-methods)
        result)))

  (test-equal "completion expand-file-name and existence"
    '(("/ssh:foo" "/tmp/foo" "/abs") (#t #t #t) (#t #t #t))
    (list
     (list (tramp-completion-handle-expand-file-name "foo" "/ssh:")
           (tramp-completion-handle-expand-file-name "foo" "/tmp")
           (tramp-completion-handle-expand-file-name "/abs" "/tmp"))
     (list (tramp-completion-handle-file-exists-p "/-:")
           (tramp-completion-handle-file-exists-p "/")
           (tramp-completion-handle-file-exists-p "/tmp"))
     (list (tramp-completion-handle-file-directory-p "/-:")
           (tramp-completion-handle-file-directory-p "/")
           (tramp-completion-handle-file-directory-p "/tmp"))))

  (test-equal "tramp-get-completion-user-host filters partials"
    '(#f #f #f "/ssh:user@")
    (list (tramp-get-completion-user-host "ssh" "u" "h" "user" "host")
          (tramp-get-completion-user-host "ssh" "u" "h" "user" "other")
          (tramp-get-completion-user-host "ssh" #f #f "user" "host")
          (tramp-get-completion-user-host "ssh" "us" #f "user" "host")))

  (test-equal "tramp-get-completion-methods includes the default marker"
    (list '("/-:") '())
    (list (tramp-get-completion-methods "-")
          (tramp-get-completion-methods "zzz")))

  ;; Fixtures for the parsers.
  (define base (string-append (make-temp-file "schemacs-tramp-comp" #t) "/"))
  (define (write-fixture name text)
    (call-with-output-file (string-append base name)
      (lambda (out) (display text out))))
  (define (sorted result)
    (sort result (lambda (a b)
                   (string<? (or (cadr a) "") (or (cadr b) "")))))
  (write-fixture "rhosts" "host1 user1\nhost2 user2 # comment\n# full comment\n\nhost3\n")
  (write-fixture "hosts" "127.0.0.1 localhost\n::1 ip6-localhost\n10.0.0.5 host5 alias\n")
  (write-fixture "shosts" "host1.example.com,user1\nhost2.example.com\n")
  (write-fixture "sconfig" "Host foo bar\n  Host baz\n")
  (write-fixture "netrc" "machine host1 login user1 password pass1 port ssh\nmachine host2 login user2 password pass2\n")
  (mkdir (string-append base "shostkeys"))
  (mkdir (string-append base "sknownhosts"))
  (mkdir (string-append base "putty"))
  (for-each (lambda (f) (write-fixture (string-append "shostkeys/" f) ""))
            '("key_1_host1.example.com.pub" "key_22_host2.example.com.pub"
              "notakey" ".hidden"))
  (for-each (lambda (f) (write-fixture (string-append "sknownhosts/" f) ""))
            '("host1.example.com.ssh-rsa.pub" "host2.example.com.ssh-dss.pub"
              "host3.ssh-rsa.pub" "host4.ssh-ed25519.pub" ".hidden.ssh-rsa.pub"))
  (for-each (lambda (f) (write-fixture (string-append "putty/" f) ""))
            '("winhost" "other" ".dot"))

  (test-equal "tramp-parse-* match Emacs 31.1"
    '( (("user1" "host1") ("user2" "host2") (#f "host3"))
       ((#f "127.0.0.1") (#f "::1") (#f "10.0.0.5"))
       ((#f "host1.example.com") (#f "host2.example.com"))
       ((#f #f) (#f "foo") (#f "bar") (#f "baz"))
       ((#f "host1.example.com") (#f "host2.example.com"))
       ((#f ".hidden") (#f "host1.example.com")
        (#f "host2.example.com") (#f "host3"))
       ((#f ".dot") (#f "other") (#f "winhost"))
       (("user1" "host1") ("user2" "host2")) )
    (list
     (tramp-parse-rhosts (string-append base "rhosts"))
     (tramp-parse-hosts (string-append base "hosts"))
     (tramp-parse-shosts (string-append base "shosts"))
     (tramp-parse-sconfig (string-append base "sconfig"))
     (sorted (tramp-parse-shostkeys (string-append base "shostkeys")))
     (sorted (tramp-parse-sknownhosts (string-append base "sknownhosts")))
     (sorted (tramp-parse-putty (string-append base "putty")))
     (parameterize ((*auth-sources* (list (string-append base "netrc"))))
       (tramp-parse-netrc (string-append base "netrc")))))

  (test-equal "passwd and group line parsers"
    '( (("root" "localhost") ("alice" "localhost"))
       (("developers" "localhost")) )
    (list
     (with-temp-buffer
       (insert "root:x:0:0:root:/root:/bin/bash\nalice:x:1000:1000:User:/home/alice:/bin/bash\n")
       (goto-char (point-min))
       (let loop ((acc '()))
         (if (eobp) (reverse acc)
             (let ((item (tramp-parse-passwd-group)))
               (loop (if item (cons item acc) acc))))))
     (with-temp-buffer
       (insert (string-append "developers:x:1001:" (user-login-name)
                              ":Group:/x:/bin/false\n"))
       (goto-char (point-min))
       (let loop ((acc '()))
         (if (eobp) (reverse acc)
             (let ((item (tramp-parse-etc-group-group)))
               (loop (if item (cons item acc) acc))))))))

  (test-equal "tramp-parse-auth-sources uses auth-source-search"
    (list '(("user1" "host1")) #f)
    (parameterize ((*auth-sources* (list (string-append base "netrc"))))
      (list
       (parameterize ((*tramp-completion-use-auth-sources* #t))
         (tramp-parse-auth-sources "ssh"))
       (parameterize ((*tramp-completion-use-auth-sources* #f))
         (tramp-parse-auth-sources "ssh")))))

  (test-equal "local directory completion and completion-regexp-list"
    (list
     (file-name-all-completions "" base)
     '("rhosts")
     "rhosts"
     '("rhosts"))
    (parameterize ((*non-essential* #t))
      (list
       (tramp-completion-handle-file-name-all-completions "" base)
       (tramp-completion-handle-file-name-all-completions "rh" base)
       (tramp-completion-handle-file-name-completion "rh" base)
       (parameterize ((*completion-regexp-list* '("^r")))
         (tramp-completion-handle-file-name-all-completions "" base))))))

  (test-equal "skeleton variables and seams"
    '(#f #t #f #f #t (#t #t) (() ()))
    (list (*tramp-tolerate-tilde*)
          (parameterize ((*tramp-tolerate-tilde* #t))
            (*tramp-tolerate-tilde*))
          (*tramp-tolerate-tilde*)
          (tramp-sh-file-name-handler-p 'x)
          (parameterize ((*tramp-sh-file-name-handler-p-function*
                          (lambda (v) #t)))
            (tramp-sh-file-name-handler-p 'x))
          (list (custom-variable-p '*tramp-use-file-attributes*)
                (*tramp-use-file-attributes*))
          (list (hook-name-value 'tramp-handle-file-local-copy-hook)
                (hook-name-value 'tramp-handle-write-region-hook))))

  (test-equal "hooks are registered"
    '(#t #t)
    (list (hook-name-bound? 'tramp-handle-file-local-copy-hook)
          (hook-name-bound? 'tramp-handle-write-region-hook)))

  (test-equal "expand-file-name skeleton passes local names through"
    (list (expand-file-name "foo" "/tmp")
          (expand-file-name "foo" "/tmp")
          "/tmp")
    (with-temp-buffer
      (list
       (tramp-skeleton-expand-file-name "foo" "/tmp"
                                        (set! localname "changed"))
       (expand-file-name "foo" "/tmp")
       (tramp-skeleton-expand-file-name "" "/tmp"
                                        (set! localname "changed")))))

  (test-equal "make-process skeleton answers nil for nil ARGS"
    #f
    (let ((args #f))
      (tramp-skeleton-make-process args #f #f (+ 1 2))))

(test-end "schemacs_net_tramp")

(test-begin "schemacs_net_tramp_common_handlers")
(parameterize ((*non-essential* #t))
  (test-equal "directory-file-name strips trailing slash but not root"
    '("/ssh:host:/tmp/x" "/ssh:host:/")
    (list (tramp-handle-directory-file-name "/ssh:host:/tmp/x/")
          (tramp-handle-directory-file-name "/ssh:host:/")))
  (test-equal "file-name-directory and nondirectory operate on localname"
    '("/ssh:host:/tmp/" "x")
    (list (tramp-handle-file-name-directory "/ssh:host:/tmp/x")
          (tramp-handle-file-name-nondirectory "/ssh:host:/tmp/x")))
  (test-equal "file-name-as-directory adds the slash to the localname"
    "/ssh:host:/tmp/x/"
    (tramp-handle-file-name-as-directory "/ssh:host:/tmp/x"))
  (test-equal "an empty localname is a directory"
    #t
    (tramp-handle-file-directory-p "/ssh:host:"))
  (test-equal "file-selinux-context returns the nil context"
    (list #f #f #f #f)
    (tramp-handle-file-selinux-context "/ssh:host:/x"))
  (test-equal "file-remote-p identifies parts without a connection"
    '("/ssh:host:" "ssh" "/tmp/x")
    (list (tramp-handle-file-remote-p "/ssh:host:/tmp/x")
          (tramp-handle-file-remote-p "/ssh:host:/tmp/x" 'method)
          (tramp-handle-file-remote-p "/ssh:host:/tmp/x" 'localname)))
  (test-equal "file-remote-p handler answers nil for a local name"
    #f
    (tramp-handle-file-remote-p "/tmp/x"))
  (test-equal "tramp-equal-remote is t for two local names"
    #t
    (tramp-equal-remote "/tmp/a" "/tmp/b"))
  (test-equal "tramp-mode-string-to-int converts ls mode strings"
    '(493 2541)
    (list (tramp-mode-string-to-int "drwxr-xr-x")
          (tramp-mode-string-to-int "-rwsr-xr-x")))
  (test-equal "tramp-allow-unsafe-temporary-files is a custom option"
    '(#f #t)
    (list (*tramp-allow-unsafe-temporary-files*)
          (custom-variable-p '*tramp-allow-unsafe-temporary-files*)))
  (test-equal "tramp-shell-quote-argument quotes like Emacs"
    '("a\\ b" "~x")
    (list (tramp-shell-quote-argument "a b")
          (tramp-shell-quote-argument "~x")))
  (test-equal "tramp-send-command seam signals until the backend lands"
    #t
    (guard (e (#t #t))
      ((*tramp-send-command-function*) 'vec "cmd")
      #f))
  (test-equal "tramp-error signals the named condition and message"
    '((file-missing (file-missing "Opening input file: /x")
                    "Opening input file: /x")
      (user-error (user-error "Bad x") "Bad x"))
    (list
     (condition-case e (tramp-error #f 'file-missing "Opening input file: %s" "/x")
       (file-missing (list (car e) e (error-message-string e))))
     (condition-case e (tramp-error #f 'user-error "Bad %s" "x")
       (user-error (list (car e) e (error-message-string e)))))))
(test-end "schemacs_net_tramp_common_handlers")

(test-begin "schemacs_net_tramp_process_attributes")
(let ((b (allocate-buffer)))
  (set-buffer b)
  (test-equal "tramp-ps-time reads the ps time format"
    '(93784.5 3723 0)
    (list
     (with-temp-buffer
       (insert "  1-02:03:04.5") (goto-char (point-min))
       (tramp-ps-time))
     (with-temp-buffer
       (insert "  01:02:03") (goto-char (point-min))
       (tramp-ps-time))
     (with-temp-buffer
       (insert "  00:00:00") (goto-char (point-min))
       (tramp-ps-time))))
  (test-equal "tramp-process-attributes-ps-args matches Emacs"
    '("-eww" "-o"
      "pid,euid,euser,egid,egroup,comm:80,state,ppid,pgrp,sess,tname,tpgid,min_flt,maj_flt,times,pri,nice,thcount,vsize,rss,etimes,pcpu,pmem,args")
    tramp-process-attributes-ps-args)
  (test-equal "tramp-process-attributes-ps-format has Emacs's shape"
    '((pid . number) (comm . 80) (args))
    (list (car tramp-process-attributes-ps-format)
          (assq 'comm tramp-process-attributes-ps-format)
          (assq 'args tramp-process-attributes-ps-format)))
  (test-equal "tramp-get-process-attributes returns this process's attributes"
    '(#t #t #t #t #t)
    (let* ((v (tramp-dissect-file-name "/ssh:host:/" 't))
           (attrs (tramp-get-process-attributes v)))
      (tramp-flush-connection-property v " process-attributes")
      (let loop ((rest attrs))
        (if (not (pair? rest))
            (list #f #f #f #f #f)
            (let* ((entry (car rest))
                   (pid (cdr (assq 'pid entry))))
              (if (equal? pid (getpid))
                  (list (integer? pid)
                        (integer? (cdr (assq 'ppid entry)))
                        (string? (cdr (assq 'user entry)))
                        (string? (cdr (assq 'args entry)))
                        (integer? (cdr (assq 'vsize entry))))
                  (loop (cdr rest)))))))))
(test-end "schemacs_net_tramp_process_attributes")


(test-begin "schemacs_net_tramp_multi_hop")
(let* ((tm (resolve-module '(schemacs net tramp)))
       (old-methods (module-ref tm 'tramp-methods)))
  (module-set! tm 'tramp-methods
               (list
                (list "my"
                      (list 'tramp-login-args
                            '(("ssh" "%u@%h") ("" "%h") ("-p" "%p")))
                      (list 'tramp-login-program "ssh %u %x"))
                (list "noh" (list 'tramp-login-args '(("su" "-" "root"))))
                (list "nol" (list 'tramp-login-program "x"))))
  (test-equal "tramp-multi-hop-p-hook is registered"
    #t
    (hook-name-bound? 'tramp-multi-hop-p-hook))
  (parameterize ((*tramp-sh-file-name-handler-p-function* (lambda (v) #f)))
    (test-equal "tramp-multi-hop-p is false without a sh handler or hook"
      #f
      (tramp-multi-hop-p (tramp-dissect-file-name "/my:box:/x" 't)))
    (test-equal "tramp-multi-hop-p consults its hook"
      '(hook yes)
      (parameterize ((tramp-multi-hop-p-hook
                      (list (lambda (v) '(hook yes)))))
        (tramp-multi-hop-p (tramp-dissect-file-name "/my:box:/x" 't)))))
  (parameterize ((*tramp-sh-file-name-handler-p-function* (lambda (v) #t)))
    (test-equal "tramp-multi-hop-p is the method's login-args with a sh handler"
      '((("ssh" "%u@%h") ("" "%h") ("-p" "%p")))
      (list (tramp-multi-hop-p (tramp-dissect-file-name "/my:box:/x" 't)))))
  (test-equal "tramp-add-hops records the filename's hop as an ad-hoc proxy"
    '("^target$" #f "/my:host1:" #t)
    (parameterize ((*tramp-default-proxies-alist* '())
                   (*tramp-default-user* #f)
                   (*tramp-default-host* "localhost"))
      (let ((v (tramp-dissect-file-name "/my:host1|my:target:/tmp/x" 't)))
        (tramp-add-hops v)
        (let ((entry (car (*tramp-default-proxies-alist*))))
          (list (car entry) (cadr entry) (caddr entry)
                (not (not (get-text-property 0 'tramp-ad-hoc (caddr entry)))))))))
  (test-equal "tramp-add-hops replaces a stale entry when show-ad-hoc is on"
    '(1 "/my:host1:" 1 (keep-debug keep-password keep-processes))
    (parameterize ((*tramp-default-proxies-alist*
                    (list (list "^target$" #f "/my:old:")))
                   (*tramp-show-ad-hoc-proxies* #t)
                   (*tramp-default-user* #f)
                   (*tramp-default-host* "localhost"))
      (let ((v (tramp-dissect-file-name "/my:host1|my:target:/tmp/x" 't))
            (cleanups '()))
        (parameterize ((*tramp-cleanup-connection-function*
                        (lambda args (set! cleanups (cons args cleanups)))))
          (tramp-add-hops v))
        (let ((entries (*tramp-default-proxies-alist*)))
          (list (length entries) (caddr (car entries))
                (length cleanups) (cdr (car cleanups)))))))
  (parameterize ((*tramp-sh-file-name-handler-p-function* (lambda (v) #t))
                 (*tramp-default-user* #f)
                 (*tramp-default-host* "localhost"))
    (test-equal "tramp-compute-multi-hops expands a matching proxy"
      '(("my" #f "host1" "") ("my" #f "target" "/x"))
      (parameterize ((*tramp-default-proxies-alist*
                      (list (list "target" #f "/my:host1:"))))
        (map (lambda (v)
               (list (tramp-file-name-method v) (tramp-file-name-user v)
                     (tramp-file-name-host v) (tramp-file-name-localname v)))
             (tramp-compute-multi-hops
              (tramp-dissect-file-name "/my:target:/x" 't)))))
    (test-equal "tramp-compute-multi-hops replaces %u in a proxy"
      '(("my" "alice" "host1") ("my" "alice" "target"))
      (parameterize ((*tramp-default-proxies-alist*
                      (list (list "target" #f "/my:%u@host1:"))))
        (map (lambda (v)
               (list (tramp-file-name-method v) (tramp-file-name-user v)
                     (tramp-file-name-host v)))
             (tramp-compute-multi-hops
              (tramp-dissect-file-name "/my:alice@target:/x" 't)))))
    (test-equal "tramp-compute-multi-hops rejects a proxy cycle"
      #t
      (parameterize ((*tramp-default-proxies-alist*
                      (list (list "target" #f "/my:target:"))))
        (condition-case e
            (begin
              (tramp-compute-multi-hops
               (tramp-dissect-file-name "/my:target:" 't))
              #f)
          (user-error
           (string-prefix? "Cycle proxy definition" (error-message-string e)))
          (error #f))))
    (test-equal "tramp-compute-multi-hops rejects an unsupported method"
      #t
      (parameterize ((*tramp-default-proxies-alist*
                      (list (list "target" #f "/my:host1:"))))
        (condition-case e
            (begin
              (tramp-compute-multi-hops
               (tramp-dissect-file-name "/nol:target:/x" 't))
              #f)
          (user-error (string-prefix? "Method" (error-message-string e)))
          (error #f))))
    (test-equal "tramp-compute-multi-hops rejects a host without %h"
      #t
      (parameterize ((*tramp-default-proxies-alist* '()))
        (condition-case e
            (begin
              (tramp-compute-multi-hops
               (tramp-dissect-file-name "/noh:notlocal:/x" 't))
              #f)
          (user-error (string-prefix? "Host name" (error-message-string e)))
          (error #f)))))
  (let ((v (tramp-dissect-file-name "/my:alice@box:/x" 't)))
    (test-equal "tramp-expand-args expands nested args and drops empty items"
      '("ssh" "alice@box" "-p" "22")
      (tramp-expand-args v 'tramp-login-args #f
                         #\h "box" #\u "alice" #\p "22"))
    (test-equal "tramp-expand-args expands a string args value"
      "ssh alice x"
      (tramp-expand-args v 'tramp-login-program #f
                         #\u "alice" #\h "box" #\x "x"))
    (test-equal "tramp-expand-args reads connection-local extra specs"
      "ssh alice extra"
      (let ((buf (tramp-get-connection-buffer v)))
        (set-buffer-local-value! buf 'tramp-extra-expand-args
                                 (list #\x "extra"))
        (tramp-expand-args v 'tramp-login-program #f
                           #\x "override" #\u "alice" #\h "box"))))
  (module-set! tm 'tramp-methods old-methods))
(test-end "schemacs_net_tramp_multi_hop")


(test-begin "schemacs_net_tramp_process_handlers")
(let* ((tm (resolve-module '(schemacs net tramp)))
       (old-methods (module-ref tm 'tramp-methods)))
  (module-set! tm 'tramp-methods
               (list (list "my"
                           (list 'tramp-login-args '(("ssh" "%h")))
                           (list 'tramp-login-program "ssh"))
                     (list "da" (list 'tramp-direct-async '("sh")))))
  (test-equal "tramp-handle-memory-info returns four integer KB values"
    #t
    (let ((r (tramp-handle-memory-info)))
      (and (pair? r) (= (length r) 4)
           (let loop ((x r))
             (if (null? x) #t
                 (and (integer? (car x)) (>= (car x) 0) (loop (cdr x)))))
           (> (car r) 0)
           (>= (car r) (cadr r)))))
  (test-equal "tramp-post-process-creation records the vector and taints the buffer"
    '(#t #f #t (process "/bin/true"))
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (let ((v (tramp-dissect-file-name "/my:box:/x" 't))
            (p #f))
        (set! p (make-process ':name "tramp-post-proc"
                              ':command '("/bin/true")
                              ':buffer b))
        (tramp-post-process-creation p v)
        (let ((r (list (eq? (process-get p 'tramp-vector) v)
                       (process-query-on-exit-flag p)
                       (if (member b tramp-tainted-remote-process-buffers) #t #f)
                       (list 'process (car (process-command p))))))
          (delete-process p)
          r))))
  (test-equal "tramp-taint-remote-process-buffer and its remover"
    '(#t #f)
    (let ((b (allocate-buffer)))
      (tramp-taint-remote-process-buffer b)
      (let ((first (if (memq b tramp-tainted-remote-process-buffers) #t #f)))
        (set-buffer b)
        (tramp-delete-tainted-remote-process-buffer-function)
        (list first
              (if (memq b tramp-tainted-remote-process-buffers) #t #f)))))
  (test-equal "tramp-handle-make-symbolic-link reports the fallback error"
    "make-symbolic-link not supported"
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (condition-case e
          (begin (tramp-handle-make-symbolic-link "/x" "/my:box:/y") #f)
        (remote-file-error (error-message-string e))
        (error (error-message-string e)))))
  (test-equal "tramp-handle-process-attributes returns the matching alist or nil"
    '((pid . 42) #f)
    (let ((b (allocate-buffer))
          (old (module-ref tm 'tramp-get-process-attributes)))
      (set-buffer b)
      (set!buffer-default-directory b "/my:box:/x/")
      (module-set! tm 'tramp-get-process-attributes
                   (lambda (v)
                     (list (list (cons 'pid 42) (cons 'comm "x"))
                           (list (cons 'pid 7) (cons 'comm "y")))))
      (dynamic-wind
        (lambda () #f)
        (lambda ()
          (list (assq 'pid (tramp-handle-process-attributes 42))
                (tramp-handle-process-attributes 99)))
        (lambda ()
          (module-set! tm 'tramp-get-process-attributes old)))))
  (test-equal "tramp-direct-async-process-p requires the method parameter"
    '(#f #t)
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (set!buffer-default-directory b "/my:box:/x/")
      (let ((no (tramp-direct-async-process-p ':buffer #f ':stderr #f)))
        (set!buffer-default-directory b "/da:box:/x/")
        (let ((v (tramp-dissect-file-name "/da:box:/x/" 't)))
          (tramp-set-connection-property
           tramp-null-hop "direct-async-process-warned" #t)
          (tramp-set-connection-property v "direct-async-process" #t)
          (let ((yes (tramp-direct-async-process-p ':buffer #f ':stderr #f)))
            (tramp-flush-connection-property v "direct-async-process")
            (list (if no #t #f) (if yes #t #f)))))))
  (module-set! tm 'tramp-methods old-methods))
(test-end "schemacs_net_tramp_process_handlers")


(test-begin "schemacs_net_tramp_shell_and_modtime")

(define *tramp-test-display* (make <test-display>))
(current-display *tramp-test-display*)
(define tramp-test-frame
  (new-frame (get-buffer-create "tramp-next-tests") 24 80))

(let ((tm (resolve-module '(schemacs net tramp)))
      (old-methods (module-ref (resolve-module '(schemacs net tramp))
                               'tramp-methods))
      (tf (make-temp-file "tramp-probe")))
  (module-set! tm 'tramp-methods
               (list (list "ssh" (list 'tramp-login-program "ssh"))))
  (call-with-output-file tf (lambda (port) (write-string "hello\n" port)))
  (define (remote-p-handler op . args)
    (cond
     ((eq? op 'file-remote-p)
      (apply tramp-handle-file-remote-p args))
     ;; `expand-file-name' is a file primitive that now dispatches to the
     ;; handler; this mock only stands in for `file-remote-p', so keep the
     ;; name as it is (the handler body's own call is not what is tested).
     ((eq? op 'expand-file-name) (car args))
     (else (error "unhandled ~a" op))))
  (define (handler-alist)
    (list (cons tramp-file-name-regexp remote-p-handler)))

  (test-equal "tramp-handle-substitute-in-file-name substitutes and strips"
    '("/ssh:box:/tmp/bar/x" "/ssh:box:/foo" "/ssh:box:/:/tmp/x")
    (parameterize ((*process-environment* (cons "FOO=bar" '()))
                   (*file-name-handler-alist* (handler-alist)))
      (list (tramp-handle-substitute-in-file-name "/ssh:box:/tmp/$FOO/x")
            (tramp-handle-substitute-in-file-name "/ssh:box:/tmp//foo")
            (tramp-handle-substitute-in-file-name "/ssh:box:/:/tmp/x"))))

  (test-equal "tramp time constants and tramp-defined-time"
    '((0 0 0 1000) (-1 65535) #f #f (0 0 0 0))
    (list tramp-time-dont-know tramp-time-doesnt-exist
          (tramp-defined-time tramp-time-dont-know)
          (tramp-defined-time tramp-time-doesnt-exist)
          (tramp-defined-time '(0 0 0 0))))

  (test-equal "tramp-time-diff is the difference in seconds"
    65536.0
    (tramp-time-diff '(1 0 0 0) '(0 0 0 0)))

  (test-equal "tramp stat and gio constants"
    '("/////" "\\/\\/\\/\\/\\/" 8)
    (list tramp-stat-marker tramp-stat-quoted-marker
          (length tramp-gio-events)))

  (test-equal "tramp-handle-set-visited-file-modtime records the remote mtime"
    #t
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (set!buffer-file-name b tf)
      (set-visited-file-modtime 0)
      (tramp-handle-set-visited-file-modtime)
      (time-equal-p (visited-file-modtime)
                    (file-attribute-modification-time (file-attributes tf)))))

  (test-equal "tramp-handle-set-visited-file-modtime ignores the sentinel time"
    #t
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (set!buffer-file-name b tf)
      (set-visited-file-modtime 0)
      (tramp-handle-set-visited-file-modtime tramp-time-dont-know)
      (eqv? (visited-file-modtime) 0)))

  (test-equal "tramp-handle-set-visited-file-modtime needs a visiting buffer"
    #t
    (with-temp-buffer
      (if (string-contains
           (condition-case err
               (begin (tramp-handle-set-visited-file-modtime) "")
             (error (error-message-string err)))
           "not visiting a file")
          #t
          #f)))

  (test-equal "tramp-handle-verify-visited-file-modtime early answers"
    '(#t #t)
    (list (with-temp-buffer (tramp-handle-verify-visited-file-modtime))
          (let ((b (allocate-buffer)))
            (set-buffer b)
            (set!buffer-file-name b tf)
            (tramp-handle-verify-visited-file-modtime))))

  (test-equal "tramp-handle-start-file-process starts a process"
    #t
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (set!buffer-default-directory b "/tmp/")
      (let ((p (tramp-handle-start-file-process
                "tramp-probe" b "/bin/sh" "-c" "echo start-ok")))
        (let loop ((i 0))
          (when (and (< i 100)
                     (not (string-contains (buffer-string) "start-ok")))
            (accept-process-output p 0.05)
            (loop (+ i 1))))
        (let ((ok (string-contains (buffer-string) "start-ok")))
          (delete-process p)
          (if ok #t #f)))))

  (test-equal "tramp-handle-shell-command synchronous output"
    '(0 "hi\n")
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (set!buffer-default-directory b "/tmp/")
      (let ((ret (tramp-handle-shell-command "echo hi" #t)))
        (list ret (buffer-string)))))

  (test-equal "tramp-handle-shell-command asynchronous output"
    #t
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (set!buffer-default-directory b "/tmp/")
      (parameterize ((*current-frame* tramp-test-frame)
                     (*current-buffer* b))
        (let ((p (tramp-handle-shell-command "echo async-ok &" #t)))
          (let loop ((i 0))
            (when (and (< i 100)
                       (not (string-contains (buffer-string) "async-ok")))
              (accept-process-output p 0.05)
              (loop (+ i 1))))
          (let ((ok (string-contains (buffer-string) "async-ok")))
            (when (processp p) (delete-process p))
            (if ok #t #f))))))

  (test-equal "tramp-handle-file-notify-add-watch reports unsupported"
    "File notification not supported for ‘/ssh:box:/tmp/x’"
    (parameterize ((*file-name-handler-alist* (handler-alist)))
      (condition-case e
          (begin (tramp-handle-file-notify-add-watch
                  "/ssh:box:/tmp/x" #f #f)
                 #f)
        (file-notify-error (error-message-string e))
        (error (error-message-string e)))))

  (test-equal "tramp-handle-file-notify-valid-p checks the watched name"
    '(#t #f)
    (let ((b (allocate-buffer))
          (w (make-temp-file "tramp-watch")))
      (set-buffer b)
      (set!buffer-default-directory b "/tmp/")
      (let ((p (make-process ':name "tramp-watch-proc"
                             ':command '("/bin/sleep" "5")
                             ':buffer b)))
        (process-put p 'tramp-watch-name w)
        (let ((before (if (tramp-handle-file-notify-valid-p p) #t #f)))
          (delete-file w)
          (let ((after (if (tramp-handle-file-notify-valid-p p) #t #f)))
            (delete-process p)
            (list before after))))))

  (test-equal "tramp-directory-watched finds a process's watch name"
    '(#t #f)
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (set!buffer-default-directory b "/tmp/")
      (let ((p (make-process ':name "tramp-dir-proc"
                             ':command '("/bin/sleep" "5")
                             ':buffer b)))
        (process-put p 'tramp-watch-name "/tmp/")
        (let ((yes (if (tramp-directory-watched "/tmp/") #t #f)))
          (delete-process p)
          (list yes (if (tramp-directory-watched "/nonexistent-dir/") #t #f))))))

  (test-equal "tramp-file-notify-process-sentinel tolerates a dead process"
    #t
    (let ((b (allocate-buffer)))
      (set-buffer b)
      (let ((p (make-process ':name "tramp-sentinel-proc"
                             ':command '("/bin/sleep" "5")
                             ':buffer b)))
        (delete-process p)
        (tramp-file-notify-process-sentinel p "killed")
        #t)))

  (delete-file tf)
  (module-set! tm 'tramp-methods old-methods))
(test-end "schemacs_net_tramp_shell_and_modtime")


(test-begin "schemacs_net_tramp_actions")

(let ((b (allocate-buffer))
      (tm (resolve-module '(schemacs net tramp))))
  (set-buffer b)
  (define old-methods (module-ref tm 'tramp-methods))
  (module-set! tm 'tramp-methods
               (list (list "ssh" (list 'tramp-login-program "ssh"))))
  (define vec (tramp-dissect-file-name "/ssh:box:/tmp/x" #t))
  (define (buf-text) (with-current-buffer b (buffer-string)))
  (define (wait-for p needle)
    (let loop ((i 0))
      (cond ((>= i 200) #f)
            ((string-contains (buf-text) needle) #t)
            (else (accept-process-output p 0.02) (loop (+ i 1))))))
  (define (make-proc name cmd)
    (let ((p (make-process ':name name ':command cmd ':buffer b)))
      (process-put p 'tramp-vector vec)
      (tramp-set-connection-property vec " process-buffer" b)
      (tramp-set-connection-property vec " process-name" name)
      p))
  (parameterize ((*inhibit-message* #t)
                 (*current-frame* tramp-test-frame)
                 (*password-cache* #f))
    (test-equal "tramp-action-succeed throws ok"
      '(tramp-action ok)
      (catch 'tramp-action
        (lambda () (tramp-action-succeed #f vec))
        (lambda (k . args) (cons k args))))

    (test-equal "tramp-action-permission-denied kills then throws"
      '(tramp-action permission-denied)
      (let ((p (make-proc "tramp-perm" '("/bin/sleep" "5"))))
        (let ((r (catch 'tramp-action
                   (lambda () (tramp-action-permission-denied p vec))
                   (lambda (k . args) (cons k args)))))
          (delete-process p)
          r)))

    (test-equal "tramp-action-login reads and sends the login name"
      (list #t "alice" "login: ")
      (let ((p (make-proc "tramp-login" '("/bin/cat")))
            (seen #f))
        (with-current-buffer b (erase-buffer) (insert "login: "))
        (parameterize ((*read-string-function*
                        (lambda (prompt) (set! seen prompt) "alice"))
                       (*tramp-process-action-regexp*
                        (*tramp-login-prompt-regexp*)))
          (tramp-check-for-regexp p (*tramp-login-prompt-regexp*))
          (let ((ret (tramp-action-login p vec)))
            (widen)
            (let ((got (wait-for p "alice")))
              (delete-process p)
              (list ret (if got "alice" "") seen))))))

    (test-equal "tramp-action-terminal and confirm send their text"
      '("dumb\n" "\n")
      (let ((p (make-proc "tramp-term" '("/bin/cat"))))
        (with-current-buffer b (erase-buffer))
        (tramp-action-terminal p vec)
        ;; Wait for the newline too: the expected value is "dumb\n", and
        ;; a substring check for "dumb" can return before `cat` has
        ;; written the line break, leaving a partial `buf-text`.
        (wait-for p "dumb\n")
        (let ((first (buf-text)))
          (with-current-buffer b (erase-buffer))
          (tramp-action-confirm-message p vec)
          (wait-for p "\n")
          (let ((second (buf-text)))
            (delete-process p)
            (list first second)))))

    (test-equal "tramp-action-password sends the read password"
      '(#t #t #t)
      (let ((p (make-proc "tramp-pass" '("/bin/cat")))
            (seen #f))
        (with-current-buffer b (erase-buffer) (insert "Password: "))
        (parameterize ((*read-passwd-function*
                        (lambda (prompt) (set! seen prompt) "secret"))
                       (*tramp-password-prompt-not-unique* #f)
                       (*tramp-process-action-regexp*
                        (*tramp-password-prompt-regexp*)))
          (tramp-check-for-regexp p (*tramp-password-prompt-regexp*))
          (let ((ret (tramp-action-password p vec)))
            (widen)
            (let ((got (wait-for p "secret")))
              (delete-process p)
              (list ret (if got #t #f)
                    (if (and (string? seen) (string-contains seen "Password")) #t #f)))))))

    (test-equal "tramp-action-otp-password sends and prompts with the prompt text"
      '(#t #t "Verification code ")
      (let ((p (make-proc "tramp-otp" '("/bin/cat")))
            (seen #f))
        (with-current-buffer b (erase-buffer) (insert "Verification code: "))
        (parameterize ((*read-passwd-function*
                        (lambda (prompt) (set! seen prompt) "123456"))
                       (*tramp-process-action-regexp*
                        (*tramp-otp-password-prompt-regexp*)))
          (tramp-check-for-regexp p (*tramp-otp-password-prompt-regexp*))
          (let ((ret (tramp-action-otp-password p vec)))
            (widen)
            (let ((got (wait-for p "123456")))
              (delete-process p)
              (list ret (if got #t #f) seen))))))

    (test-equal "tramp-action-ignore-message removes the matched text"
      '(#f "rest")
      (let ((p (make-proc "tramp-ign" '("/bin/sleep" "2"))))
        (with-current-buffer b (erase-buffer) (insert "login: rest"))
        (let ((ret (parameterize ((*tramp-process-action-regexp* "login: "))
                     (tramp-action-ignore-message p vec))))
          (let ((txt (buf-text)))
            (delete-process p)
            (list ret txt)))))

    (test-equal "tramp-process-one-action strips ANSI and runs the action"
      (list '(tramp-action ok) "hello login: ")
      (let ((p (make-proc "tramp-one" '("/bin/sleep" "2"))))
        (with-current-buffer b (erase-buffer)
          (insert (string #\x1b) "[31mhello login: "))
        (let ((ret (catch 'tramp-action
                     (lambda ()
                       (tramp-process-one-action
                        p vec
                        (list (list 'tramp-login-prompt-regexp
                                    'tramp-action-succeed))))
                     (lambda (k . args) (cons k args)))))
          (let ((txt (buf-text)))
            (delete-process p)
            (list ret txt)))))

    (test-equal "tramp-process-one-action accepts a starred pattern symbol"
      '(tramp-action ok)
      (let ((p (make-proc "tramp-one-star" '("/bin/sleep" "2"))))
        (with-current-buffer b (erase-buffer) (insert "login: "))
        (let ((ret (catch 'tramp-action
                     (lambda ()
                       (tramp-process-one-action
                        p vec
                        (list (list '*tramp-login-prompt-regexp*
                                    'tramp-action-succeed))))
                     (lambda (k . args) (cons k args)))))
          (delete-process p)
          ret)))

    (test-equal "tramp-process-actions success deletes the region from pos"
      "login: "
      (let ((p (make-proc "tramp-act-pos" '("/bin/sleep" "2"))))
        (with-current-buffer b (erase-buffer) (insert "junk\nlogin: "))
        (tramp-process-actions
         p vec 1
         (list (list 'tramp-login-prompt-regexp 'tramp-action-succeed)))
        (let ((txt (buf-text)))
          (delete-process p)
          txt)))

    (test-equal "tramp-process-actions error branches report Emacs messages"
      '(#t #t #t #t #t)
      (map (lambda (exit)
             (let ((p (make-proc "tramp-act-err" '("/bin/sleep" "5"))))
               (with-current-buffer b (erase-buffer) (insert "login: "))
               (let ((msg (with-current-buffer b
                            (condition-case e
                                (tramp-process-actions
                                 p vec #f
                                 (list (list 'tramp-login-prompt-regexp
                                             (lambda (proc v)
                                               (throw 'tramp-action exit)))))
                              (error (error-message-string e))))))
                 (cond
                  ((eq? exit 'permission-denied)
                   (if (string-contains msg "Permission denied") #t #f))
                  ((eq? exit 'process-died)
                   (if (string-contains msg "Tramp failed to connect") #t #f))
                  ((eq? exit 'timeout)
                   (if (string-contains msg "Timeout reached") #t #f))
                  ((eq? exit 'out-of-band-failed)
                   (if (string-contains msg "Copy failed") #t #f))
                  (else (if (string-contains msg "Login failed") #t #f))))))
           '(permission-denied process-died timeout out-of-band-failed default)))

    (test-equal "tramp-check-for-regexp removes echoed marker lines"
      '(1 "PROMPT" #f)
      (let ((p (make-proc "tramp-echo" '("/bin/sleep" "2"))))
        (with-current-buffer b
          (erase-buffer)
          (insert (concat tramp-echo-mark tramp-echo-mark) "hello\nPROMPT"))
        (tramp-set-connection-property p "check-remote-echo" #t)
        (let ((found (tramp-check-for-regexp p "PROMPT")))
          (let ((txt (buf-text))
                (prop (tramp-get-connection-property p "check-remote-echo")))
            (delete-process p)
            (list found txt prop)))))

    (test-equal "tramp-search-regexp searches backward from point-max"
      (list 5 5 #f)
      (let ((p (make-proc "tramp-search" '("/bin/sleep" "2"))))
        (with-current-buffer b (erase-buffer) (insert "abc PROMPT"))
        (let* ((found (tramp-search-regexp "PROMPT"))
               (pt (point))
               (miss (begin (goto-char (point-min))
                            (tramp-search-regexp "NOPE"))))
          (delete-process p)
          (list found pt miss))))

    (test-equal "tramp-send-string converts newlines and chunks"
      "abcd\n"
      (let ((p (make-proc "tramp-send" '("/bin/cat"))))
        (with-current-buffer b (erase-buffer))
        (tramp-set-connection-property p "chunksize" 2)
        (tramp-send-string vec "abcd")
        (wait-for p "abcd")
        (let ((txt (buf-text)))
          (delete-process p)
          txt)))

    (test-equal "tramp-wait-for-regexp returns the position"
      '(1 #t)
      (let ((p (make-proc "tramp-wait" '("/bin/cat"))))
        (with-current-buffer b (erase-buffer))
        (tramp-send-string vec "waitme")
        (let ((found (tramp-wait-for-regexp p 1 "waitme")))
          (let ((ok (if (string-contains (buf-text) "waitme") #t #f)))
            (delete-process p)
            (list found ok)))))

    (test-equal "tramp-wait-for-regexp signals when the process died"
      #t
      (let ((p (make-proc "tramp-wait-dead" '("/bin/true")))
            (old-dir (default-directory)))
        (set!buffer-default-directory b "/ssh:box:/tmp/")
        (let loop ((i 0))
          (when (and (< i 100) (process-live-p p))
            (accept-process-output p 0.02) (loop (+ i 1))))
        (let ((msg (with-current-buffer b
                     (condition-case e (tramp-wait-for-regexp p #f "NOPE")
                       (error (error-message-string e))))))
          (set!buffer-default-directory b old-dir)
          (delete-process p)
          (if (and (string? msg) (string-contains msg "Process has died")) #t #f))))

    (test-equal "tramp-process-sentinel records exit status and returns nil"
      '(#f #t)
      (let ((p (make-proc "tramp-sentinel" '("/bin/sleep" "5"))))
        (with-current-buffer b (erase-buffer) (insert "text"))
        (delete-process p)
        (let ((ret (tramp-process-sentinel p "killed")))
          (let ((same (equal? (tramp-get-connection-property
                               vec " process-exit-status")
                              (process-exit-status p))))
            (tramp-flush-connection-properties vec)
            (list ret (if same #t #f))))))

    (test-equal "with-tramp-locked-connection locks, clears and refuses reentry"
      (list #t #f "Forbidden reentrant call of Tramp" '(non-essential non-essential))
      (let ((p (make-proc "tramp-lock" '("/bin/sleep" "5"))))
        (let ((during (with-tramp-locked-connection p
                        (tramp-get-connection-property p "locked"))))
          (let ((after (tramp-get-connection-property p "locked")))
            (tramp-set-connection-property p "locked" #t)
            (let ((err (with-current-buffer b
                         (condition-case e
                             (with-tramp-locked-connection p "body")
                           (error (error-message-string e))))))
              (let ((noness (parameterize
                                ((debug-ignored-errors
                                  (cons 'remote-file-error (debug-ignored-errors))))
                              (catch 'non-essential
                                (lambda () (with-tramp-locked-connection p "body"))
                                (lambda (k . args) (cons k args))))))
                (tramp-flush-connection-property p "locked")
                (delete-process p)
                (list during after err noness)))))))

    (test-equal "tramp-accept-process-output keeps the connection unlocked"
      '(#f #f)
      (let ((p (make-proc "tramp-accept" '("/bin/sleep" "5"))))
        (let ((r1 (tramp-get-connection-property p "locked"))
              (r2 (tramp-accept-process-output p)))
          (let ((done (list r1 r2)))
            (delete-process p)
            done))))

    (test-equal "tramp-get-inode and tramp-get-device are cached"
      '(#t #t #t)
      (let ((v (tramp-dissect-file-name "/ssh:devhost:/tmp/inode-test" #t)))
        (let ((i1 (tramp-get-inode v))
              (i2 (tramp-get-inode v)))
          (let ((d1 (tramp-get-device v))
                (d2 (tramp-get-device v)))
            (list (equal? i1 i2) (equal? d1 d2)
                  (and (pair? d1) (= (car d1) -1)))))))

    (test-equal "tramp-read-passwd reads, prompts and clears"
      '("pw" "pw" #t #f)
      (let* ((pw-vec (tramp-dissect-file-name "/ssh:pwuser@passhost#2222:/tmp/pw" #t))
             (pname (tramp-buffer-name pw-vec))
             (p (make-process ':name pname ':command '("/bin/cat") ':buffer b))
             (seen '()))
        (process-put p 'tramp-vector pw-vec)
        (tramp-set-connection-property pw-vec " process-buffer" b)
        (with-current-buffer b (erase-buffer) (insert "Password: "))
        (parameterize ((*password-cache* #f)
                       (*read-passwd-function*
                        (lambda (prompt) (set! seen (cons prompt seen)) "pw")))
          (let ((r1 (tramp-read-passwd p))
                (r2 (tramp-read-passwd-without-cache p "Prompt? "))
                (save (procedure? tramp-password-save-function))
                (clear (tramp-clear-passwd pw-vec)))
            (delete-process p)
            (list r1 r2 (and save (string? (car seen)))
                  (if (equal? clear #f) #f clear))))))

    (test-equal "tramp-action-process-alive checks the process"
      '(#f (tramp-action process-died))
      (let ((p (make-proc "tramp-alive" '("/bin/sleep" "5"))))
        (let ((live (tramp-action-process-alive p vec)))
          (delete-process p)
          (let ((dead (catch 'tramp-action
                        (lambda () (tramp-action-process-alive p vec))
                        (lambda (k . args) (cons k args)))))
            (list live dead)))))

    (test-equal "tramp-action-out-of-band classifies the exit"
      '((tramp-action ok) (tramp-action ok) (tramp-action out-of-band-failed))
      (map (lambda (spec)
             (with-current-buffer b (erase-buffer))
             (let ((p (make-process ':name (car spec) ':command (cadr spec)
                                    ':buffer b)))
               (process-put p 'tramp-vector vec)
               (let loop ((i 0))
                 (when (and (< i 100) (process-live-p p))
                   (accept-process-output p 0.02) (loop (+ i 1))))
               (let ((r (catch 'tramp-action
                          (lambda () (tramp-action-out-of-band p vec))
                          (lambda (k . args) (cons k args)))))
                 (delete-process p)
                 r)))
           '(("tramp-oob-ok" ("/bin/sh" "-c" "exit 0"))
             ("tramp-oob-ign"
              ("/bin/sh" "-c" "printf 'set mode: Operation not permitted'; exit 1"))
             ("tramp-oob-fail" ("/bin/sh" "-c" "exit 1")))))

    (test-equal "tramp-action-show-message waits for new output"
      #t
      (let ((p (make-process ':name "tramp-showmsg"
                             ':command '("/bin/sh" "-c" "sleep 0.2; printf done")
                             ':buffer b)))
        (with-current-buffer b (erase-buffer) (insert "banner"))
        (let ((ret (parameterize ((*tramp-process-action-regexp* "banner"))
                     (with-current-buffer b
                       (tramp-check-for-regexp p "banner"))
                     (tramp-action-show-message p vec))))
          (delete-process p)
          (if ret #t #f))))

    (test-equal "tramp-handle-file-notify-rm-watch validates and kills"
      '(#t #t)
      (let ((p (make-proc "tramp-rmwatch" '("/bin/sleep" "5"))))
        (let ((dead (begin (tramp-handle-file-notify-rm-watch p)
                           (not (process-live-p p))))
              (bad (with-current-buffer b
                     (condition-case e
                         (tramp-handle-file-notify-rm-watch "notproc")
                       (file-notify-error
                        (if (string-contains (error-message-string e)
                                             "Not a valid descriptor")
                            #t #f))
                       (error #f)))))
          (delete-process p)
          (list bad (if dead #t #f))))))
  (module-set! tm 'tramp-methods old-methods))

(test-end "schemacs_net_tramp_actions")

(test-begin "schemacs_net_tramp_utility")

  ;; Emacs 31.1 (`emacs -Q --batch -l`): the mode string conversions
  ;; and permission formatting, measured directly.
  (test-equal "tramp-file-mode-from-int"
    '("-rw-r--r--" "drwxr-xr-x" "lrwxrwxrwx" "-rwsr-xr-x"
      "-rwSr-----" "drwxr-xr-t" "drwxrwxrwt")
    (map tramp-file-mode-from-int
         (list #o100644 #o40755 #o120777 #o104755 #o104640
               #o41755 #o41777)))
  (test-equal "tramp-mode-string-to-int round-trips"
    '(420 493 511 2541 2464 1005 1023)
    (map tramp-mode-string-to-int
         '("-rw-r--r--" "drwxr-xr-x" "lrwxrwxrwx" "-rwsr-xr-x"
           "-rwSr-----" "drwxr-xr-t" "drwxrwxrwt")))
  (test-equal "tramp-file-mode-permissions"
    '("rws" "rwS" "rwx" "---" "r-s" "r-x")
    (list (tramp-file-mode-permissions 7 #t "s")
          (tramp-file-mode-permissions 6 #t "s")
          (tramp-file-mode-permissions 7 #f "t")
          (tramp-file-mode-permissions 0 #f "t")
          (tramp-file-mode-permissions 5 #t "s")
          (tramp-file-mode-permissions 5 #f "s")))

  (test-equal "tramp-get-local-uid/gid answer the local identity"
    (list (user-uid) (user-login-name) (group-gid) (group-name (group-gid)))
    (list (tramp-get-local-uid 'integer)
          (tramp-get-local-uid 'string)
          (tramp-get-local-gid 'integer)
          (tramp-get-local-gid 'string)))
  (test-assert "tramp-get-local-locale is a locale"
    (member (tramp-get-local-locale)
            '("en_US.utf8" "C.utf8" "en_US.UTF-8" "C")))

  (test-equal "tramp-subst-strs-in-string applies in order"
    '("ccc" "y_ay")
    (list (tramp-subst-strs-in-string
           '(("a" . "b") ("b" . "c")) "aba")
          (tramp-subst-strs-in-string
           '(("x" . "y") ("/" . "_a")) "x/y")))

  (test-equal "tramp-read-id-output sets connection properties"
    '(1000 "chris" 1000 "chris" (1000 4 27) ("chris" "adm" "sudo"))
    (let* ((v (tramp-dissect-file-name "/ssh:idbox:/tmp/x" #t))
           (buf (get-buffer-create " *tramp-id-test*")))
      (tramp-flush-connection-properties v)
      (tramp-set-connection-property v " process-buffer" buf)
      (with-current-buffer buf
        (erase-buffer)
        (insert "uid=1000(chris) gid=1000(chris) groups=1000(chris),4(adm),27(sudo)\n"))
      (tramp-read-id-output v)
      (let ((r (list (tramp-get-connection-property v "uid-integer")
                     (tramp-get-connection-property v "uid-string")
                     (tramp-get-connection-property v "gid-integer")
                     (tramp-get-connection-property v "gid-string")
                     (tramp-get-connection-property v "groups-integer")
                     (tramp-get-connection-property v "groups-string"))))
        (tramp-flush-connection-properties v)
        r)))

  (test-equal "tramp-delete-temp-file-function removes the temp file"
    #f
    (let* ((name (make-temp-file "tramp-temp-del-"))
           (buf (get-buffer-create " *tramp-temp-del*")))
      (with-current-buffer buf
        (set!tramp-temp-buffer-file-name name)
        (tramp-delete-temp-file-function)
        (file-exists-p name))))

  (test-equal "tramp-handle-temporary-file-directory uses default-directory"
    #t
    (with-temp-buffer
      (set!buffer-default-directory (current-buffer) "/tmp/")
      (equal? (tramp-handle-temporary-file-directory)
              (expand-file-name "/tmp/"))))

  (test-equal "tramp-handle-make-nearby-temp-file creates the file"
    '(#t #t)
    (with-temp-buffer
      (set!buffer-default-directory (current-buffer) "/tmp/")
      (let* ((name (tramp-handle-make-nearby-temp-file
                    "tramp-near-" #f ".txt"))
             (existed (and (string? name) (file-exists-p name) #t))
             (right-suffix
              (and (string? name)
                   (> (string-length name) 4)
                   (string=? (substring name
                                        (- (string-length name) 4))
                             ".txt"))))
        (when existed (delete-file name))
        (list existed (if right-suffix #t #f)))))

  (test-equal "tramp-set-file-uid-gid on a local file runs chown"
    0
    (let* ((file (make-temp-file "tramp-chown-"))
           (status (tramp-set-file-uid-gid
                    file (user-uid) (group-gid))))
      (delete-file file)
      status))

  (test-equal "tramp-call-process captures output in a buffer"
    '(0 "hi" 0 "yo")
    (with-temp-buffer
      (let ((r1 (tramp-call-process #f "printf" #f #t #f "hi"))
            (o1 (buffer-string)))
        (erase-buffer)
        (let ((out (get-buffer-create " *tramp-cp-out*")))
          (with-current-buffer out (erase-buffer))
          (let ((r2 (tramp-call-process #f "printf" #f out #f "yo")))
            (with-current-buffer out
              (list r1 o1 r2 (buffer-string))))))))

  (test-equal "tramp-call-process-region sends the region"
    '(0 "hello")
    (with-temp-buffer
      (insert "hello")
      (let ((out (get-buffer-create " *tramp-cpr-out*")))
        (with-current-buffer out (erase-buffer))
        (let ((r (tramp-call-process-region
                  #f (point-min) (point-max) "cat" #f out)))
          (with-current-buffer out
            (list r (buffer-string)))))))

  (test-equal "tramp-process-lines splits lines"
    '("a" "b")
    (tramp-process-lines #f "printf" "a\nb\n"))

  (test-equal "tramp-process-running-p finds this process"
    '(#t #f)
    (list (tramp-process-running-p "guile")
          (tramp-process-running-p "tramp-no-such-process")))

  (test-equal "tramp-get-remote-null-device for the null hop"
    "/dev/null"
    (tramp-get-remote-null-device tramp-null-hop))

  (test-equal "tramp-convert-file-attributes converts the list"
    '("-rw-r--r--" "chris" 1000 #f #t)
    (let* ((v (tramp-dissect-file-name "/ssh:convhost:/tmp/attr" #t))
           (loc "attr")
           (attr (list #f 1 (cons "chris" 1000) (cons "chris" 1000)
                       10 20 30 42 33188 5 12.5 #f "ctx")))
      (tramp-flush-connection-properties v)
      (tramp-set-connection-property v "gid-integer" 0)
      (let* ((r1 (tramp-convert-file-attributes v loc 'string attr))
             (r2 (tramp-convert-file-attributes v loc 'integer attr)))
        (tramp-flush-connection-properties v)
        (list (nth 8 r1) (nth 2 r1) (nth 2 r2)
              (car r1)
              (if (pair? (nth 11 r1)) #t #f)))))

  (test-equal "tramp-handle-make-process runs through the login program"
    '("remote value\n" #f #t exit)
    (let* ((tm (resolve-module '(schemacs net tramp)))
           (old-methods (module-ref tm 'tramp-methods))
           (old-env (*tramp-remote-process-environment*))
           (script (make-temp-file "tramp-mock-login-" #f ".sh"))
           (tb (get-buffer-create " *tramp-mp-out*"))
           (cmd (list "/bin/sh" "-c" "echo \"$TRAMP_TEST\""))
           (p #f))
      (call-with-output-file script
        (lambda (port)
          (write-string "#!/bin/sh\nexec /bin/sh -c \"$*\"\n" port)))
      (set-file-modes script #o755)
      (with-current-buffer tb (erase-buffer))
      (dynamic-wind
        (lambda () #f)
        (lambda ()
          (module-set! tm 'tramp-methods
                       (list (list "trampmock"
                                   (list 'tramp-login-program script))))
          (*tramp-remote-process-environment* '("TRAMP_TEST=remote value"))
          (let ((b (allocate-buffer)))
            (set-buffer b)
            (set!buffer-default-directory b "/trampmock:host:/tmp/")
            (set! p (tramp-handle-make-process
                     ':name "tramp-mp-test"
                     ':buffer tb
                     ':command cmd
                     ':noquery #t))))
        (lambda ()
          (module-set! tm 'tramp-methods old-methods)
          (*tramp-remote-process-environment* old-env)))
      (let loop ((i 0))
        (when (and (< i 100) (process-live-p p))
          (accept-process-output p 0.05)
          (loop (+ i 1))))
      (let ((result
             (with-current-buffer tb
               (list (buffer-string)
                     (process-query-on-exit-flag p)
                     (equal? (process-get p 'remote-command) cmd)
                     (process-status p)))))
        (if p (delete-process p))
        (delete-file script)
        result)))

  (test-equal "tramp-handle-make-auto-save-file-name transforms the remote name"
    (expand-file-name "#!ssh:box:!tmp!foo.txt#"
                      (*temporary-file-directory*))
    (let* ((tm (resolve-module '(schemacs net tramp)))
           (old-methods (module-ref tm 'tramp-methods))
           (buf (get-buffer-create " *tramp-as-name*")))
      (module-set! tm 'tramp-methods
                   (list (list "ssh" (list 'tramp-login-program "ssh"))))
      (with-current-buffer buf
        (set!buffer-file-name buf "/ssh:box:/tmp/foo.txt")
        (let ((result
               (parameterize ((*tramp-allow-unsafe-temporary-files* #t))
                 (tramp-handle-make-auto-save-file-name))))
          (module-set! tm 'tramp-methods old-methods)
          result))))

  (test-equal "tramp-local-environment-variable-p checks local and global env"
    '(#t #f #t)
    (let ((entry (if (pair? (*process-environment*))
                     (car (*process-environment*))
                     "PATH=/usr/bin")))
      (with-temp-buffer
        (list (if (tramp-local-environment-variable-p entry) #t #f)
              (if (tramp-local-environment-variable-p
                   "TRAMP-NO-SUCH=1")
                  #t #f)
              (begin
                (set-buffer-local-value! (current-buffer)
                                         'process-environment
                                         (list "TRAMP-LOCAL=1"))
                (if (tramp-local-environment-variable-p
                     "TRAMP-LOCAL=1")
                    #t #f))))))

  (test-equal "tramp-lock-file-info-regexp parses USER@HOST.PID[:BOOT]"
    '(0 "alice" "host" "123")
    (let ((info "alice@host.123:456"))
      (list (string-match tramp-lock-file-info-regexp info)
            (match-string 1 info)
            (match-string 2 info)
            (match-string 3 info))))
  (test-equal "tramp-signal-process sends a remote kill through the seam"
    (list 0 "\\kill -TERM 4242" "box")
    (let ((tm (resolve-module '(schemacs net tramp)))
          (old-methods (module-ref (resolve-module '(schemacs net tramp))
                                   'tramp-methods))
          (seen #f))
      (module-set! tm 'tramp-methods
                   (list (list "ssh" (list 'tramp-login-program "ssh"))))
      (let ((result
             (parameterize ((*tramp-send-command-and-check-function*
                             (lambda (vec command)
                               (set! seen (list vec command))
                               #t)))
               (list (tramp-signal-process 4242 'TERM "/ssh:box:/tmp/x")
                     (cadr seen)
                     (tramp-file-name-host (car seen))))))
        (module-set! tm 'tramp-methods old-methods)
        result)))
  (test-equal "tramp-handle-make-lock-file-name follows the options"
    (list "/ssh:box:/tmp/.#foo.txt" #f #f)
    (let ((tm (resolve-module '(schemacs net tramp)))
          (old-methods (module-ref (resolve-module '(schemacs net tramp))
                                   'tramp-methods)))
      (module-set! tm 'tramp-methods
                   (list (list "ssh" (list 'tramp-login-program "ssh"))))
      (let ((result
             (list (tramp-handle-make-lock-file-name "/ssh:box:/tmp/foo.txt")
                   (parameterize ((*remote-file-name-inhibit-locks* #t))
                     (tramp-handle-make-lock-file-name "/ssh:box:/tmp/foo.txt"))
                   (parameterize ((*create-lockfiles* #f))
                     (tramp-handle-make-lock-file-name "/ssh:box:/tmp/foo.txt")))))
        (module-set! tm 'tramp-methods old-methods)
        result)))

(test-end "schemacs_net_tramp_utility")
