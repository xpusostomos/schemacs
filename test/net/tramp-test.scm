;; Tests for `(schemacs net tramp)': GNU Emacs's `lisp/net/tramp.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch -l /tmp/em-tramp1.el').

(import (scheme base) (scheme write)
        (only (guile) usleep)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs buffer) allocate-buffer set-buffer default-directory
              set!buffer-default-directory)
        (only (schemacs simple) *non-essential*)
        (only (schemacs fileio) *file-name-handler-alist*)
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
              with-tramp-timeout with-tramp-progress-reporter)
        (only (schemacs fns) concat nth)
        (only (schemacs format-spec) format-spec-make)
        (only (schemacs editfns) *inhibit-message*))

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


(test-end "schemacs_net_tramp")
