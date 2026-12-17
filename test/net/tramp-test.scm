;; Tests for `(schemacs net tramp)': GNU Emacs's `lisp/net/tramp.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch -l /tmp/em-tramp1.el').

(import (scheme base) (scheme write)
        (only (guile) usleep call-with-output-file mkdir sort)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs buffer) allocate-buffer set-buffer default-directory
              set!buffer-default-directory)
        (only (schemacs simple) *non-essential*)
        (only (schemacs fileio) *file-name-handler-alist*)
        (only (schemacs files) make-temp-file expand-file-name)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs custom) custom-variable-p)
        (only (schemacs hook-table) hook-name-bound? hook-name-value)
        (only (schemacs diredc) file-name-all-completions)
        (only (schemacs minibuf) *completion-regexp-list*)
        (only (schemacs auth-source) *auth-sources*)
        (only (schemacs env) getenv)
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
              tramp-shell-quote-argument *tramp-send-command-function*)
        (only (schemacs fns) concat nth)
        (only (schemacs format-spec) format-spec-make)
        (only (schemacs editfns) *inhibit-message* user-login-name
              insert goto-char point-min eobp))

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
    (tramp-completion-handle-file-name-nondirectory "/ssh:host:/tmp/foo/bar"))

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
      #f)))
(test-end "schemacs_net_tramp_common_handlers")
