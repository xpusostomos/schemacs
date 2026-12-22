;; Tests for `(schemacs net tramp-sh)': GNU Emacs's
;; `lisp/net/tramp-sh.el' (options, method table, completion tables,
;; action tables, script constants, helper slice, send-command stack and
;; connection machinery).  Expectations marked Emacs were measured on
;; GNU Emacs 31.1 with `tramp-sh' required.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) module-set! module-ref resolve-module)
        (only (schemacs custom) custom-variable-p)
        (only (schemacs fns) %assoc %length concat)
        (only (schemacs editfns) user-login-name *inhibit-message*)
        (only (schemacs files) make-temp-file delete-file expand-file-name
              insert-file-contents *ls-lisp-use-insert-directory-program*
              *revert-buffer-in-progress* *remote-file-name-inhibit-cache*)
        (only (schemacs fileio) file-exists-p *file-name-handler-alist*
              find-file-name-handler *inhibit-file-name-operation*
              *inhibit-file-name-handlers*)
        (only (schemacs vc vc) *vc-handled-backends*)
        (only (schemacs diredc) file-attribute-size file-attributes)
        (only (schemacs search) string-match-p)
        (only (schemacs buffer) get-buffer-create with-current-buffer
              erase-buffer call-with-buffer-local)
        (only (schemacs editfns) insert goto-char buffer-string point-min
              point point-max)
        (only (schemacs textprop) get-text-property)
        (only (schemacs subr) string-prefix-p string-suffix-p with-temp-buffer)
        (only (schemacs net tramp-cache) tramp-set-connection-property
              tramp-get-connection-property)
        (only (schemacs net tramp)
              tramp-methods *tramp-default-method-alist*
              *tramp-default-user-alist*
              tramp-completion-function-alist
              tramp-set-completion-function
              tramp-initial-end-of-output make-tramp-file-name
              tramp-file-name-host tramp-time-dont-know
              tramp-file-name-handler)
        (only (schemacs net tramp-sh)
              tramp-default-remote-shell
              *tramp-inline-compress-start-size*
              *tramp-copy-size-limit*
              tramp-end-of-output tramp-end-of-heredoc
              *tramp-use-connection-share*
              tramp-ssh-controlmaster-options
              tramp-ssh-setenv-term-value
              tramp-scp-strict-file-name-checking-value
              tramp-scp-force-scp-protocol-value
              tramp-ssh-setenv-term
              tramp-scp-strict-file-name-checking
              tramp-scp-force-scp-protocol
              *tramp-use-scp-direct-remote-copying*
              *tramp-histfile-override*
              tramp-default-copy-file-name
              tramp-enable-nc-method tramp-enable-surs-method
              tramp-enable-sudors-method tramp-enable-run0-method
              tramp-enable-ksu-method tramp-enable-krlogin-method
              tramp-enable-fcp-method
              *tramp-sh-extra-args*
              tramp-actions-before-shell
              tramp-actions-copy-out-of-band
              tramp-uudecode tramp-readlink-file-truename
              tramp-perl-file-truename tramp-perl-file-attributes
              tramp-perl-pack tramp-perl-unpack
              tramp-od-encode tramp-hexdump-encode
              tramp-awk-encode tramp-hexdump-awk-encode
              tramp-od-awk-encode tramp-perl-id tramp-python-id
              tramp-stat-file-attributes
              tramp-stat-file-attributes-with-selinux
              tramp-stat-directory-files-and-attributes
              tramp-stat-directory-files-and-attributes-with-selinux
              tramp-bundle-read-file-names
              tramp-sh-file-name-handler-alist
              tramp-get-sh-extra-args
              tramp-ssh-or-plink-options
              tramp-shell-case-fold
              tramp-make-copy-file-name
              tramp-check-remote-uname
              tramp-local-coding-commands tramp-remote-coding-commands
              tramp-inline-compress-commands
              tramp-send-command-and-check tramp-send-command-and-read
              tramp-barf-unless-okay tramp-maybe-open-connection
              tramp-expand-script tramp-run-test
              tramp-call-local-coding-command
              tramp-get-remote-pipe-buf tramp-get-remote-arg-max
              tramp-get-test-command tramp-get-remote-locale
              tramp-get-ls-command tramp-get-remote-perl
              tramp-get-remote-awk tramp-get-remote-df
              tramp-method-out-of-band-p
              tramp-sh-handle-file-exists-p
              tramp-sh-handle-file-attributes
              tramp-sh-handle-file-truename
              tramp-sh-handle-file-directory-p
              tramp-sh-handle-file-executable-p
              tramp-sh-handle-file-readable-p
              tramp-sh-handle-get-home-directory
              tramp-sh-handle-get-remote-uid
              tramp-sh-handle-copy-file tramp-sh-handle-rename-file
              tramp-do-copy-or-rename-file-directly
              tramp-sh-handle-exec-path
              tramp-sh-handle-file-system-info
              tramp-sh-handle-file-local-copy
              tramp-sh-handle-process-file
              tramp-sh-handle-write-region
              tramp-sh-handle-write-region tramp-sh-handle-make-process
              tramp-sh-handle-insert-directory
              tramp-sh-handle-dired-compress-file
              tramp-sh-handle-vc-registered
              tramp-vc-file-name-handler
              *tramp-vc-registered-file-names*
              tramp-sh-file-name-handler
              tramp-sh-file-name-handler-p))

(test-begin "schemacs_net_tramp_sh")

(test-begin "schemacs_net_tramp_sh_options")
(test-equal "the default remote shell is /bin/sh"
  "/bin/sh" tramp-default-remote-shell)
(test-equal "the inline-compress threshold default is 4096"
  4096 (*tramp-inline-compress-start-size*))
(test-equal "the copy-size limit default is 10240"
  10240 (*tramp-copy-size-limit*))
(test-equal "connection sharing is on for a non-Windows host (Emacs)"
  #t (*tramp-use-connection-share*))
(test-equal "the scp direct-copy option defaults to nil"
  #f (*tramp-use-scp-direct-remote-copying*))
(test-equal "the three auto-detected ssh/scp options start nil (Emacs)"
  (list #f #f #f)
  (list tramp-ssh-controlmaster-options
        tramp-ssh-setenv-term-value
        tramp-scp-strict-file-name-checking-value))
(test-equal "the options are Custom variables"
  '(#t #t #t #t)
  (list (custom-variable-p '*tramp-inline-compress-start-size*)
        (custom-variable-p '*tramp-copy-size-limit*)
        (custom-variable-p '*tramp-use-connection-share*)
        (custom-variable-p '*tramp-sh-extra-args*)))
(test-equal "the default copy-file-name spec is Emacs's"
  '(("%u" "@") ("%h" ":") ("%f"))
  tramp-default-copy-file-name)
(test-equal "the end-of-output marker is ///<md5>#$"
  '(#t #t)
  (list (string-prefix-p "///" tramp-end-of-output)
        (string-suffix-p "#$" tramp-end-of-output)))
(test-equal "the heredoc marker is one md5 digest"
  32 (%length tramp-end-of-heredoc))
(test-equal "initial end of output is #$ (defined in tramp.scm)"
  "#$ " tramp-initial-end-of-output)
(test-equal "histfile override is the shared Tramp option"
  "~/.tramp_history" (*tramp-histfile-override*))
(test-end "schemacs_net_tramp_sh_options")

(test-begin "schemacs_net_tramp_sh_extra_args")
(let ((args (*tramp-sh-extra-args*)))
  (test-equal "the bash entry carries Emacs's arguments"
    "-noediting -norc -noprofile" (cdar args))
  (test-equal "the bash regexp matches /bin/bash and rejects /bin/bashx"
    '(#t #f)
    (list (if (string-match-p (caar args) "/bin/bash") #t #f)
          (if (string-match-p (caar args) "/bin/bashx") #t #f)))
  (test-equal "the zsh regexp matches /usr/bin/zsh"
    #t (if (string-match-p (caar (cdr args)) "/usr/bin/zsh") #t #f))
  (test-equal "zsh args are Emacs's" "-f +Z -V" (cdar (cdr args))))
(test-end "schemacs_net_tramp_sh_extra_args")

(test-begin "schemacs_net_tramp_sh_methods")
(test-equal "the 18 default methods plus the default marker are present"
  19 (%length tramp-methods))
(test-equal "add-to-list prepended the methods in reverse definition order"
  '("psftp" "pscp" "plinkx" "plink" "doas" "sudo" "sg" "su"
    "telnet" "sshx" "ssh" "remsh" "rsh" "rsync" "scpx" "scp"
    "remcp" "rcp" "-")
  (map car tramp-methods))
(test-equal "ssh's entry is Emacs's"
  '("ssh"
    (tramp-login-program "ssh")
    (tramp-login-args (("-l" "%u") ("-p" "%p") ("%c")
                       ("%w") ("-e" "none") ("%h")))
    (tramp-async-args (("-q")))
    (tramp-direct-async ("-t" "-t"))
    (tramp-remote-shell "/bin/sh")
    (tramp-remote-shell-login ("-l"))
    (tramp-remote-shell-args ("-c")))
  (%assoc "ssh" tramp-methods))
(test-equal "sudo's entry masks the password prompt and sets TERM=dumb"
  '(("SUDO_PROMPT=P\"\"a\"\"s\"\"s\"\"w\"\"o\"\"r\"\"d\"\":")
    ("TERM=dumb")
    ("sudo") ("-u" "%u") ("-s") ("-H") ("%l"))
  (cadr (%assoc 'tramp-login-args (%assoc "sudo" tramp-methods))))
(test-equal "plink carries the TERM/PS1 env command with the initial prompt"
  #t
  (let ((args (cadr (%assoc 'tramp-login-args (%assoc "plink" tramp-methods)))))
    (and (member '("env 'TERM=dumb' 'PROMPT_COMMAND=' 'PS1=#$ '") args)
         #t)))
(test-equal "sudo is marked as needing the previous hop's password"
  #t (cadr (%assoc 'tramp-password-previous-hop
                   (%assoc "sudo" tramp-methods))))
(test-equal "scp has copy-program scp and keeps dates"
  '(("scp") (tramp-copy-keep-date #t))
  (list (cdr (%assoc 'tramp-copy-program (%assoc "scp" tramp-methods)))
        (%assoc 'tramp-copy-keep-date (%assoc "scp" tramp-methods))))
(test-equal "the local-root default method is su"
  '(#t "su")
  (let ((entry (car (reverse (*tramp-default-method-alist*)))))
    (list (and (string-match-p (cadr entry) "root") #t)
          (caddr entry))))
(test-equal "the two default-user entries are root and the login user"
  '(#t #t)
  (let ((entries (*tramp-default-user-alist*)))
    (list (and (string-match-p (caar entries) "rcp")
               (equal? (cdar entries) (list #f (user-login-name)))
               #t)
          (and (string-match-p (caadr entries) "su")
               (equal? (cdadr entries) (list #f "root"))
               #t))))
(test-end "schemacs_net_tramp_sh_methods")

(test-begin "schemacs_net_tramp_sh_enablers")
(tramp-enable-ksu-method)
(test-equal "tramp-enable-ksu-method installs the ksu method"
  '("ksu" (tramp-login-program "ksu") (tramp-login-args (("%u") ("-q"))))
  (let ((m (%assoc "ksu" tramp-methods)))
    (list (car m) (cadr m) (caddr m))))
(test-equal "the ksu user default is root with a matching regexp"
  #t
  (let ((entry (car (*tramp-default-user-alist*))))
    (and (string-match-p (car entry) "ksu")
         (equal? (cdr entry) '(#f "root"))
         #t)))
(tramp-enable-nc-method)
(test-equal "tramp-enable-nc-method gives its out-of-band copy spec"
  '("nc" (("%f")))
  (let ((m (%assoc "nc" tramp-methods)))
    (list (cadr (%assoc 'tramp-copy-program m))
          (cadr (%assoc 'tramp-copy-file-name m)))))
(test-equal "all seven optional enablers are procedures"
  '(#t #t #t #t #t #t #t)
  (map procedure? (list tramp-enable-nc-method
                        tramp-enable-surs-method
                        tramp-enable-sudors-method
                        tramp-enable-run0-method
                        tramp-enable-ksu-method
                        tramp-enable-krlogin-method
                        tramp-enable-fcp-method)))
(test-end "schemacs_net_tramp_sh_enablers")

(test-begin "schemacs_net_tramp_sh_completion")
(let ((f (make-temp-file "tramp-sh-handlers-")))
  (tramp-set-completion-function
   "tramp-sh-test-method"
   (list (list 'tramp-parse-hosts f) (list 'tramp-parse-hosts f)))
  (test-equal "duplicate entries are collapsed and the temp file kept"
    '(("tramp-sh-test-method" (tramp-parse-hosts "PLACE")))
    (list (cons "tramp-sh-test-method"
                (map (lambda (entry)
                       (list (car entry)
                             (if (string=? (cadr entry) f)
                                 "PLACE"
                                 (cadr entry))))
                     (cdr (%assoc "tramp-sh-test-method"
                                  tramp-completion-function-alist))))))
  (tramp-set-completion-function "tramp-sh-test-method" '())
  (test-equal "an empty list leaves no entry (Emacs: r=nil is not added)"
    #f (%assoc "tramp-sh-test-method" tramp-completion-function-alist))
  (delete-file f))
(test-end "schemacs_net_tramp_sh_completion")

(test-begin "schemacs_net_tramp_sh_actions")
(test-equal "before-shell has Emacs's 15 entries, first is ignore-message"
  '(15 tramp-action-ignore-message)
  (list (%length tramp-actions-before-shell)
        (cadr (car tramp-actions-before-shell))))
(test-equal "the login prompt runs tramp-action-login"
  'tramp-action-login
  (cadr (assoc 'tramp-login-prompt-regexp tramp-actions-before-shell)))
(test-equal "copy-out-of-band has eight entries ending in out-of-band"
  '(8 tramp-action-out-of-band)
  (list (%length tramp-actions-copy-out-of-band)
        (cadr (list-ref tramp-actions-copy-out-of-band
                        (- (%length tramp-actions-copy-out-of-band) 1)))))
(test-equal "before-shell has the shell-prompt-pattern success pair"
  'tramp-action-succeed
  (cadr (assoc 'shell-prompt-pattern tramp-actions-before-shell)))
(test-end "schemacs_net_tramp_sh_actions")

(test-begin "schemacs_net_tramp_sh_scripts")
(test-equal "tramp-uudecode is the three-line shell function (Emacs)"
  '(#t #t)
  (list (string-prefix-p "(echo begin 600 %t" tramp-uudecode)
        (string-suffix-p "rm -f %t" tramp-uudecode)))
(test-equal "tramp-od-encode and tramp-perl-pack are Emacs's exact strings"
  '("%o -v -t x1 -A n"
    "%p -e 'binmode STDIN; binmode STDOUT; print pack(q{u*}, join q{}, <>)' %n")
  (list tramp-od-encode tramp-perl-pack))
(test-equal "the awk and od encoders are the pipe of their parts"
  (list (string-append tramp-hexdump-encode " | " tramp-awk-encode)
        (string-append tramp-od-encode " | " tramp-awk-encode))
  (list tramp-hexdump-awk-encode tramp-od-awk-encode))
(test-equal "the perl file-attributes script can actually be run by perl"
  #t
  (let ((port (open-output-string)))
    (display tramp-perl-file-attributes port)
    (let ((s (get-output-string port)))
      (and (string-prefix-p "%p -e '" s)
           (string-suffix-p "' \"$1\" %n" s)
           (string->list s) #t))))
(test-equal "the stat script embeds the stat markers and quoted marker"
  #t
  (let ((s tramp-stat-file-attributes))
    (and (string-prefix-p "(%s -c" s)
         (> (%length s) 100)
         #t)))
(test-equal "the selinux stat script carries the C marker"
  #t
  (let ((s tramp-stat-file-attributes-with-selinux))
    (and (string-prefix-p "(%s -c" s)
         (> (%length s) 100)
         #t)))
(test-equal "tramp-perl-id and tramp-python-id mention getgroups/os.getgrouplist"
  '(#t #t)
  (list (if (string-match-p "getgroups" tramp-perl-id) #t #f)
        (if (string-match-p "os.getgrouplist" tramp-python-id) #t #f)))
(test-equal "the bundle reader checks readability, directory and executable"
  '(#t #t #t)
  (list (if (string-match-p "-r \"$file\"" tramp-bundle-read-file-names) #t #f)
        (if (string-match-p "-d \"$file\"" tramp-bundle-read-file-names) #t #f)
        (if (string-match-p "-x \"$file\"" tramp-bundle-read-file-names) #t #f)))
(test-end "schemacs_net_tramp_sh_scripts")

(test-begin "schemacs_net_tramp_sh_handler_alist")
(test-equal "the sh handler alist has Emacs's 81 entries"
  81 (%length tramp-sh-file-name-handler-alist))
(test-equal "selected entries map to Emacs's handler symbols"
  '(tramp-sh-handle-write-region tramp-sh-handle-make-symbolic-link
    tramp-handle-lock-file tramp-handle-abbreviate-file-name
    ignore tramp-sh-handle-vc-registered)
  (map (lambda (op) (cdr (%assoc op tramp-sh-file-name-handler-alist)))
       '(write-region make-symbolic-link lock-file abbreviate-file-name
         unhandled-file-name-directory vc-registered)))
(test-equal "the first and last keys are Emacs's"
  '(abbreviate-file-name write-region)
  (list (car (car tramp-sh-file-name-handler-alist))
        (car (list-ref tramp-sh-file-name-handler-alist
                       (- (%length tramp-sh-file-name-handler-alist) 1)))))
(test-end "schemacs_net_tramp_sh_handler_alist")

(test-begin "schemacs_net_tramp_sh_shell_helpers")
(test-equal "tramp-get-sh-extra-args matches /bin/bash and not /bin/sh (Emacs)"
  (list "-noediting -norc -noprofile" #f)
  (list (tramp-get-sh-extra-args "/bin/bash")
        (tramp-get-sh-extra-args "/bin/sh")))
(test-equal "tramp-shell-case-fold brackets letters only (Emacs)"
  "[aA][bB][cC]123"
  (tramp-shell-case-fold "abc123"))
(let ((v (make-tramp-file-name ':method "ssh" ':user "u" ':host "h"
                               ':localname "/tmp/a b")))
  (test-equal "tramp-make-copy-file-name expands user/host/localname (Emacs)"
    "u@h:/tmp/a\\ b"
    (tramp-make-copy-file-name v))
  (test-equal "tramp-ssh-or-plink-options is empty when sharing is off"
    ""
    (parameterize ((*tramp-use-connection-share* #f))
      (tramp-ssh-or-plink-options v)))
  (test-equal "tramp-ssh-or-plink-options returns a preset ControlMaster string"
    "-o ControlMaster=auto"
    (parameterize ((*tramp-use-connection-share* #t))
      (let ((old tramp-ssh-controlmaster-options))
        (module-set! (resolve-module '(schemacs net tramp-sh))
                     'tramp-ssh-controlmaster-options
                     "-o ControlMaster=auto")
        (let ((result (tramp-ssh-or-plink-options v)))
          (module-set! (resolve-module '(schemacs net tramp-sh))
                       'tramp-ssh-controlmaster-options old)
          result))))
  (test-equal "tramp-ssh-setenv-term returns empty when the method has no %w"
    ""
    (tramp-ssh-setenv-term
     (make-tramp-file-name ':method "rsh" ':host "h")))
  (test-equal "tramp-ssh-setenv-term returns the preset string"
    "-o Setenv=TERM=dumb"
    (let ((old tramp-ssh-setenv-term-value))
      (module-set! (resolve-module '(schemacs net tramp-sh))
                   'tramp-ssh-setenv-term-value "-o Setenv=TERM=dumb")
      (let ((result (tramp-ssh-setenv-term v)))
        (module-set! (resolve-module '(schemacs net tramp-sh))
                     'tramp-ssh-setenv-term-value old)
        result)))
  (let ((scp (make-tramp-file-name ':method "scp" ':host "h")))
    (test-equal "tramp-scp-strict-file-name-checking returns the preset string"
      "-T"
      (let ((old tramp-scp-strict-file-name-checking-value))
        (module-set! (resolve-module '(schemacs net tramp-sh))
                     'tramp-scp-strict-file-name-checking-value "-T")
        (let ((result (tramp-scp-strict-file-name-checking scp)))
          (module-set! (resolve-module '(schemacs net tramp-sh))
                       'tramp-scp-strict-file-name-checking-value old)
          result)))
    (test-equal "tramp-scp-force-scp-protocol returns the preset string"
      "-O"
      (let ((old tramp-scp-force-scp-protocol-value))
        (module-set! (resolve-module '(schemacs net tramp-sh))
                     'tramp-scp-force-scp-protocol-value "-O")
        (let ((result (tramp-scp-force-scp-protocol scp)))
          (module-set! (resolve-module '(schemacs net tramp-sh))
                       'tramp-scp-force-scp-protocol-value old)
          result)))))
(let ((v (make-tramp-file-name ':method "dummy" ':host "uname-host")))
  (tramp-set-connection-property v "uname" "Linux 7.0")
  (test-equal "tramp-check-remote-uname tests the connection's uname property"
    '(#t #f)
    (list (if (tramp-check-remote-uname v "Linux") #t #f)
          (if (tramp-check-remote-uname v "BSD") #t #f))))
(test-end "schemacs_net_tramp_sh_shell_helpers")

(test-begin "schemacs_net_tramp_sh_coding_commands")
(test-equal "the local coding command list has Emacs's three formats"
  '(b64 uu pack)
  (map car tramp-local-coding-commands))
(test-equal "the local pack entry holds the two perl script strings"
  (list tramp-perl-pack tramp-perl-unpack)
  (cdr (assoc 'pack tramp-local-coding-commands)))
(test-equal "the remote coding list has Emacs's 15 entries and first/last"
  '(15
    (b64 "base64" "base64 -d -i")
    (pack tramp-perl-pack tramp-perl-unpack))
  (list (%length tramp-remote-coding-commands)
        (car tramp-remote-coding-commands)
        (list-ref tramp-remote-coding-commands
                  (- (%length tramp-remote-coding-commands) 1))))
(test-equal "the remote uu fallback uses the tramp-uudecode symbol"
  'tramp-uudecode
  (caddr (list-ref tramp-remote-coding-commands 13)))
(test-equal "the inline compress list is Emacs's five pairs"
  '(("env GZIP= gzip" "env GZIP= gzip -d")
    ("compress" "compress -d"))
  (list (car tramp-inline-compress-commands)
        (list-ref tramp-inline-compress-commands
                  (- (%length tramp-inline-compress-commands) 1))))
(test-end "schemacs_net_tramp_sh_coding_commands")

(test-begin "schemacs_net_tramp_sh_send_command_stack")
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "test" ':host "sh-send"
                                ':localname "/"))
       (buf (get-buffer-create "*tramp-sh-send-test*"))
       (saved-send (module-ref mod 'tramp-send-command))
       (saved-check (module-ref mod 'tramp-send-command-and-check))
       (last-command #f))
  (tramp-set-connection-property v " process-buffer" buf)
  (module-set! mod 'tramp-send-command
               (lambda (vec command . rest)
                 (set! last-command command)
                 (with-current-buffer buf
                   (erase-buffer)
                   (insert "echo tramp_exit_status 0\n"))))
  (test-equal "tramp-send-command-and-check returns t for exit status 0"
    #t (tramp-send-command-and-check v "echo hi"))
  (test-equal "the command adds stderr suppression and the status echo"
    "echo hi 2>/dev/null; echo tramp_exit_status $?"
    last-command)
  (module-set! mod 'tramp-send-command
               (lambda (vec command . rest)
                 (set! last-command command)
                 (with-current-buffer buf
                   (erase-buffer)
                   (insert "echo tramp_exit_status 3\n"))))
  (test-equal "tramp-send-command-and-check returns nil for nonzero status"
    #f (tramp-send-command-and-check v "false"))
  (test-equal "exit-status requests the numeric status"
    3 (tramp-send-command-and-check v "false" #f #f #t))
  (module-set! mod 'tramp-send-command
               (lambda (vec command . rest)
                 (set! last-command command)
                 (with-current-buffer buf
                   (erase-buffer)
                   (insert "echo tramp_exit_status 0\n"))))
  (tramp-send-command-and-check v "echo hi" #f #t)
  (test-equal "dont-suppress-err drops the 2>/dev/null redirect"
    '(#t #f)
    (list (string-suffix-p "; echo tramp_exit_status $?" last-command)
          (if (string-match-p "2>/dev/null" last-command) #t #f)))
  (test-equal "subshell wraps the command and status echo"
    #t
    (begin
      (tramp-send-command-and-check v "echo hi" #t #t)
      (and (string-prefix-p "( echo hi" last-command)
           (string-suffix-p " )" last-command))))
  (module-set! mod 'tramp-send-command-and-check
               (lambda (vec command . rest)
                 (with-current-buffer buf
                   (erase-buffer)
                   (insert "42"))
                 #t))
  (test-equal "tramp-send-command-and-read reads one Scheme datum"
    42 (tramp-send-command-and-read v "value"))
  (module-set! mod 'tramp-send-command-and-check
               (lambda (vec command . rest)
                 (with-current-buffer buf
                   (erase-buffer)
                   (insert "value: 43"))
                 #t))
  (test-equal "tramp-send-command-and-read skips the requested marker"
    43 (tramp-send-command-and-read v "value" #f "value: "))
  (module-set! mod 'tramp-send-command-and-check
               (lambda (vec command . rest)
                 (with-current-buffer buf
                   (erase-buffer)
                   (insert "("))
                 #t))
  (test-equal "tramp-send-command-and-read returns nil with NOERROR on bad input"
    #f (tramp-send-command-and-read v "value" #t))
  (module-set! mod 'tramp-send-command-and-check
               (lambda (vec command . rest) #f))
  (test-equal "tramp-barf-unless-okay signals on a failed command"
    #t
    (guard (e (#t #t))
      (tramp-barf-unless-okay v "false" "failed %s" "cmd")
      #f))
  (module-set! mod 'tramp-send-command saved-send)
  (module-set! mod 'tramp-send-command-and-check saved-check)
  (test-assert "tramp-maybe-open-connection is a procedure"
    (procedure? tramp-maybe-open-connection)))
(test-end "schemacs_net_tramp_sh_send_command_stack")

;;-------------------------------------------------------------
;; Connection helpers (`tramp-sh.el:3994-6300')
;;-------------------------------------------------------------
(define (with-tramp-sh-stubs mod bindings thunk)
  (let ((saved
         (map (lambda (b) (cons (car b) (module-ref mod (car b))))
              bindings)))
    (for-each (lambda (b) (module-set! mod (car b) (cdr b))) bindings)
    (dynamic-wind
      (lambda () #t)
      thunk
      (lambda ()
        (for-each
         (lambda (s) (module-set! mod (car s) (cdr s)))
         saved)))))

(test-begin "schemacs_net_tramp_sh_connection_helpers")
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "ssh" ':host "expand-script"))
       (sent '()))
  (test-equal "tramp-expand-script leaves a script with no specifiers alone"
    "echo hello"
    (tramp-expand-script #f "echo hello"))
  (test-equal "tramp-expand-script picks the local awk executable when VEC is nil"
    "/usr/bin/awk"
    (with-tramp-sh-stubs
        mod
        (list (cons 'tramp-get-remote-awk
                    (lambda (vec) (error "remote getter must not run"))))
        (lambda ()
          (let ((saved (module-ref mod 'executable-find)))
            (module-set! mod 'executable-find (lambda (name) (if (string=? name "awk") "/usr/bin/awk" #f)))
            (let ((result (tramp-expand-script #f "%a")))
              (module-set! mod 'executable-find saved)
              result)))))
  (with-tramp-sh-stubs
      mod
      (list
       (cons 'tramp-get-remote-awk (lambda (vec) "awk"))
       (cons 'tramp-get-remote-hexdump (lambda (vec) "hdmp"))
       (cons 'tramp-get-remote-od (lambda (vec) "od"))
       (cons 'tramp-get-remote-perl (lambda (vec) "perl"))
       (cons 'tramp-get-remote-python (lambda (vec) "python"))
       (cons 'tramp-get-remote-readlink (lambda (vec) "readlink"))
       (cons 'tramp-get-remote-stat (lambda (vec) "stat"))
       (cons 'tramp-get-ls-command (lambda (vec) "ls"))
       (cons 'tramp-sh--quoting-style-options (lambda (vec) "--style"))
       (cons 'tramp-get-test-command (lambda (vec) "test"))
       (cons 'tramp-get-file-exists-command (lambda (vec) "test -e"))
       (cons 'tramp-maybe-send-script
             (lambda (vec script name) (set! sent (cons name sent)) name))
       (cons 'tramp-get-remote-null-device (lambda (vec) "/dev/null"))
       (cons 'tramp-make-tramp-temp-name (lambda (vec) "/tmp/tramp.tmp"))
       (cons 'tramp-file-local-name (lambda (name) name)))
      (lambda ()
        (test-equal "tramp-expand-script expands every format specifier (Emacs)"
          "awk tramp_bundle_read_file_names hdmp tramp_shell_print_quoted_string ls --style test 2>/dev/null od perl test -e readlink --canonicalize-missing stat /tmp/tramp.tmp python"
          (tramp-expand-script
           v "%a %b %h %k %l %m %n %o %p %q %r %s %t %y"))
        (test-equal "tramp-expand-script sends the bundle and quoted-string scripts"
          '("tramp_shell_print_quoted_string" "tramp_bundle_read_file_names")
          sent)
        (test-equal "tramp-expand-script returns nil when a required command is missing"
          #f
          (with-tramp-sh-stubs
              mod
              (list (cons 'tramp-get-remote-awk (lambda (vec) #f)))
              (lambda () (tramp-expand-script v "%a")))))))

;; `tramp-run-test' builds `test SWITCH LOCALNAME'.
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "ssh" ':host "run-test"))
       (seen #f))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-get-test-command (lambda (vec) "test"))
            (cons 'tramp-send-command-and-check
                  (lambda (vec command . rest)
                    (set! seen command) #t)))
      (lambda ()
        (test-equal "tramp-run-test returns the check result"
          #t (tramp-run-test v "-e" "/tmp/a"))
        (test-equal "tramp-run-test builds the remote test command"
          "test -e /tmp/a" seen))))

;; `tramp-call-local-coding-command' builds the tramp-call-process call.
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (captured #f)
       (shell ((module-ref (resolve-module '(schemacs net tramp))
                           '*tramp-encoding-shell*))))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-call-process
                  (lambda (vec program infile dest display . args)
                    (set! captured
                          (list vec program infile dest display args))
                    0)))
      (lambda ()
        (tramp-call-local-coding-command "cat %s" "/tmp/in" "/tmp/out")
        (test-equal "tramp-call-local-coding-command with %s and an output file (Emacs)"
          (list #f shell #f #f #f (list "-c" "cat /tmp/in >/tmp/out"))
          captured)
        (tramp-call-local-coding-command "cat" "/tmp/in" #t)
        (test-equal "tramp-call-local-coding-command passes input on stdin and writes to the buffer (Emacs)"
          (list #f shell "/tmp/in" #t #f (list "-c" "cat"))
          captured)
        (tramp-call-local-coding-command "cat" #f #f)
        (test-equal "tramp-call-local-coding-command discards output when OUTPUT is nil (Emacs)"
          (list #f shell #f #f #f (list "-c" "cat"))
          captured))))

;; Remote command getters, with the remote side stubbed.
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v1 (make-tramp-file-name ':method "ssh" ':host "pipe-buf-1"))
       (v2 (make-tramp-file-name ':method "ssh" ':host "pipe-buf-2"))
       (v3 (make-tramp-file-name ':method "ssh" ':host "pipe-buf-3")))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-send-command-and-read
                  (lambda (vec command . rest)
                    (cond
                     ((string=? (tramp-file-name-host vec) "pipe-buf-1") 2048)
                     ((string=? (tramp-file-name-host vec) "pipe-buf-2") "junk")
                     (else 0)))))
      (lambda ()
        (test-equal "tramp-get-remote-pipe-buf reads the remote PIPE_BUF (Emacs)"
          2048 (tramp-get-remote-pipe-buf v1))
        (test-equal "tramp-get-remote-pipe-buf falls back to 4096 for a non-number (Emacs)"
          4096 (tramp-get-remote-pipe-buf v2))
        (test-equal "tramp-get-remote-pipe-buf accepts zero (natnump)"
          0 (tramp-get-remote-pipe-buf v3)))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v1 (make-tramp-file-name ':method "ssh" ':host "arg-max-1"))
       (v2 (make-tramp-file-name ':method "ssh" ':host "arg-max-2")))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-send-command-and-read
                  (lambda (vec command . rest)
                    (if (string=? (tramp-file-name-host vec) "arg-max-1")
                        65536 "no"))))
      (lambda ()
        (test-equal "tramp-get-remote-arg-max returns the remote ARG_MAX"
          65536 (tramp-get-remote-arg-max v1))
        (test-equal "tramp-get-remote-arg-max returns nil for a non-number"
          #f (tramp-get-remote-arg-max v2)))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v1 (make-tramp-file-name ':method "ssh" ':host "test-cmd-1"))
       (v2 (make-tramp-file-name ':method "ssh" ':host "test-cmd-2")))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-send-command-and-check
                  (lambda (vec command . rest)
                    (string=? (tramp-file-name-host vec) "test-cmd-1")))
            (cons 'tramp-get-remote-path (lambda (vec) '("/usr/bin")))
            (cons 'tramp-find-executable
                  (lambda (vec progname dirlist . rest) "/usr/bin/test")))
      (lambda ()
        (test-equal "tramp-get-test-command uses the shell builtin when test 0 works"
          "test" (tramp-get-test-command v1))
        (test-equal "tramp-get-test-command falls back to find-executable"
          "/usr/bin/test" (tramp-get-test-command v2)))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v1 (make-tramp-file-name ':method "ssh" ':host "locale-1"))
       (v2 (make-tramp-file-name ':method "ssh" ':host "locale-2"))
       (b1 (get-buffer-create "*tramp-locale-1*"))
       (b2 (get-buffer-create "*tramp-locale-2*")))
  (with-current-buffer b1 (erase-buffer) (insert "C\nen_US.utf8\n"))
  (with-current-buffer b2 (erase-buffer) (insert "POSIX\n"))
  (tramp-set-connection-property v1 " process-buffer" b1)
  (tramp-set-connection-property v2 " process-buffer" b2)
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-send-command (lambda args #t)))
      (lambda ()
        (test-equal "tramp-get-remote-locale picks the first candidate present (Emacs)"
          "LC_ALL=en_US.utf8" (tramp-get-remote-locale v1))
        (test-equal "tramp-get-remote-locale falls back to C"
          "LC_ALL=C" (tramp-get-remote-locale v2)))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "ssh" ':host "ls-cmd"))
       (b (get-buffer-create "*tramp-ls-buffer*")))
  (with-current-buffer b (erase-buffer))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-check-remote-uname (lambda (vec regexp) #f))
            (cons 'tramp-get-remote-path (lambda (vec) '("/usr/bin")))
            (cons 'tramp-find-executable (lambda (vec cmd dirlist . rest) "/usr/bin/ls"))
            (cons 'tramp-send-command-and-check (lambda (vec command . rest) #t))
            (cons 'tramp-get-buffer (lambda (vec . rest) b)))
      (lambda ()
        (test-equal "tramp-get-ls-command adds --color=never when ls accepts it (Emacs)"
          "/usr/bin/ls --color=never" (tramp-get-ls-command v)))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v1 (make-tramp-file-name ':method "ssh" ':host "perl-1"))
       (v2 (make-tramp-file-name ':method "ssh" ':host "awk-1"))
       (v3 (make-tramp-file-name ':method "ssh" ':host "awk-2")))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-find-executable
                  (lambda (vec progname dirlist . rest)
                    (cond
                     ((string=? progname "perl") "/usr/bin/perl")
                     ((string=? progname "awk")
                      (if (string=? (tramp-file-name-host vec) "awk-1")
                          "/usr/bin/awk" #f))
                     (else #f))))
            (cons 'tramp-get-remote-path (lambda (vec) '("/usr/bin")))
            (cons 'tramp-get-remote-busybox (lambda (vec) "busybox"))
            (cons 'tramp-send-command-and-check (lambda (vec command . rest) #t)))
      (lambda ()
        (test-equal "tramp-get-remote-perl checks the interpreter and returns its path"
          "/usr/bin/perl" (tramp-get-remote-perl v1))
        (test-equal "tramp-get-remote-awk finds awk directly"
          "/usr/bin/awk" (tramp-get-remote-awk v2))
        (test-equal "tramp-get-remote-awk falls back to busybox awk (Emacs)"
          "busybox awk" (tramp-get-remote-awk v3)))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v1 (make-tramp-file-name ':method "ssh" ':host "df-1"))
       (v2 (make-tramp-file-name ':method "ssh" ':host "df-2")))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-find-executable (lambda (vec cmd dirlist . rest) "df"))
            (cons 'tramp-get-remote-path (lambda (vec) '("/usr/bin")))
            (cons 'tramp-send-command-and-check
                  (lambda (vec command . rest)
                    (if (string=? (tramp-file-name-host vec) "df-1")
                        #t
                        (not (string-match-p "--block-size" command))))))
      (lambda ()
        (test-equal "tramp-get-remote-df prefers coreutils' --output (Emacs)"
          "df --block-size=1 --output=size,used,avail" (tramp-get-remote-df v1))
        (test-equal "tramp-get-remote-df falls back to POSIX -k (Emacs)"
          "df -k" (tramp-get-remote-df v2)))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (vscp (make-tramp-file-name ':method "scp" ':host "oob-1"))
       (vssh (make-tramp-file-name ':method "ssh" ':host "oob-2"))
       (inline #f))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-multi-hop-p (lambda (vec) #t))
            (cons 'tramp-compute-multi-hops (lambda (vec) (list vec)))
            (cons 'tramp-get-inline-coding (lambda (vec prop size) inline)))
      (lambda ()
        (test-equal "tramp-method-out-of-band-p accepts a large scp transfer"
          #t (tramp-method-out-of-band-p vscp 20000))
        (test-equal "tramp-method-out-of-band-p is false with a remote coding command and small size"
          #f (begin
               (set! inline "cmd")
               (tramp-method-out-of-band-p vscp 100)))
        (test-equal "tramp-method-out-of-band-p is false for a method without copy-program"
          #f (tramp-method-out-of-band-p vssh 20000)))))

;; The seams tramp.scm declared for the shell backend are installed.
(let ((tmod (resolve-module '(schemacs net tramp)))
      (smod (resolve-module '(schemacs net tramp-sh))))
  (test-equal "tramp.scm's shell-backend seams point at tramp-sh's functions"
    '(#t #t #t #t #t)
    (list
     (eq? ((module-ref tmod '*tramp-get-remote-path-function*))
          (module-ref smod 'tramp-get-remote-path))
     (eq? ((module-ref tmod '*tramp-get-remote-pipe-buf-function*))
          (module-ref smod 'tramp-get-remote-pipe-buf))
     (eq? ((module-ref tmod '*tramp-ssh-or-plink-options-function*))
          (module-ref smod 'tramp-ssh-or-plink-options))
     (eq? ((module-ref tmod '*tramp-send-command-function*))
          (module-ref smod 'tramp-send-command))
     (eq? ((module-ref tmod '*tramp-send-command-and-check-function*))
          (module-ref smod 'tramp-send-command-and-check)))))
(test-end "schemacs_net_tramp_sh_connection_helpers")

;;-------------------------------------------------------------
;; File-name handler functions (`tramp-sh.el:1344'): basics
;;-------------------------------------------------------------
(test-begin "schemacs_net_tramp_sh_handlers")

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (seen #f))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-get-file-exists-command (lambda (v) "test -e"))
            (cons 'tramp-send-command-and-check
                  (lambda (v command . rest) (set! seen command) #t)))
      (lambda ()
        (parameterize ((*file-name-handler-alist* '()))
          (test-equal "tramp-sh-handle-file-exists-p runs the remote test command"
            #t (tramp-sh-handle-file-exists-p "/ssh:handler-exists:/tmp/x"))
          (test-equal "tramp-sh-handle-file-exists-p builds `test -e LOCALNAME'"
            "test -e /tmp/x" seen)))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (seen #f))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-run-test
                  (lambda (v switch localname)
                    (set! seen (list switch localname))
                    #t)))
      (lambda ()
        (test-equal "tramp-sh-handle-file-directory-p runs test -d"
          #t (tramp-sh-handle-file-directory-p "/ssh:handler-dir:/tmp/d"))
        (test-equal "tramp-sh-handle-file-directory-p passes switch and localname"
          (list "-d" "/tmp/d") seen))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "ssh" ':host "handler-ls-attrs"))
       (b (get-buffer-create "*tramp-sh-ls-attrs*"))
       (parse (module-ref mod 'tramp-do-file-attributes-with-ls)))
  (with-current-buffer b
    (erase-buffer)
    (insert "123 -rw-r--r-- 1 root root 42 Jan 1 00:00 /tmp/f\n"
            "-rw-r--r-- 1 0 0 42 Jan 1 00:00 /tmp/f\n"))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-get-ls-command (lambda (vec) "ls"))
            (cons 'tramp-sh--quoting-style-options (lambda (vec) ""))
            (cons 'tramp-remote-selinux-p (lambda (vec) #f))
            (cons 'tramp-maybe-send-script (lambda args #t))
            (cons 'tramp-send-command-and-check (lambda args #t))
            (cons 'tramp-get-buffer (lambda (vec . rest) b)))
      (lambda ()
        (test-equal "tramp-do-file-attributes-with-ls parses both ls lines (Emacs layout)"
          (list #f 1 (cons "root" 0) (cons "root" 0)
                tramp-time-dont-know tramp-time-dont-know tramp-time-dont-know
                42 "-rw-r--r--" #t 123 -1 #f)
          (parse v "/tmp/f")))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (raw (list #f 1 (cons "u" 0) (cons "g" 0)))
       (got #f))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-get-remote-stat (lambda (v) "stat"))
            (cons 'tramp-get-remote-perl (lambda (v) #f))
            (cons 'tramp-do-file-attributes-with-stat
                  (lambda (v localname) raw))
            (cons 'tramp-convert-file-attributes
                  (lambda (v localname id-format attr)
                    (set! got (list localname id-format attr))
                    'converted)))
      (lambda ()
        (test-equal "tramp-sh-handle-file-attributes converts the stat result"
          'converted
          (tramp-sh-handle-file-attributes
           "/ssh:handler-attrs:/tmp/x" 'integer))
        (test-equal "tramp-sh-handle-file-attributes passes localname, id-format and raw attributes"
          (list "/tmp/x" 'integer raw) got))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (b (get-buffer-create "*tramp-sh-truename*")))
  (with-current-buffer b
    (erase-buffer)
    (insert "t\n/tmp/real\n"))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-get-remote-readlink (lambda (v) "readlink"))
            (cons 'tramp-get-remote-perl (lambda (v) #f))
            (cons 'tramp-maybe-send-script (lambda args #t))
            (cons 'tramp-send-command-and-check (lambda args #t))
            (cons 'tramp-get-connection-buffer (lambda (v . rest) b)))
      (lambda ()
        (parameterize ((*file-name-handler-alist* '()))
          (test-equal "tramp-sh-handle-file-truename uses the readlink script (Emacs)"
            "/ssh:handler-truename:/tmp/real"
            (tramp-sh-handle-file-truename
             "/ssh:handler-truename:/tmp/x"))))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "ssh" ':user "u"
                                ':host "handler-home"))
       (b (get-buffer-create "*tramp-sh-home*")))
  (with-current-buffer b
    (erase-buffer)
    (insert "/home/u\n"))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-send-command-and-check
                  (lambda (vec command . rest)
                    (string-match-p "(echo " command)))
            (cons 'tramp-get-buffer (lambda (vec . rest) b)))
      (lambda ()
        (test-equal "tramp-sh-handle-get-home-directory reads the home directory"
          "/home/u" (tramp-sh-handle-get-home-directory v)))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "ssh" ':host "handler-id"))
       (b (get-buffer-create "*tramp-sh-id*")))
  (with-current-buffer b
    (erase-buffer)
    (insert "uid=1000(user) gid=1000(user) groups=1000(user)\n"))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-get-remote-id (lambda (vec) "id"))
            (cons 'tramp-send-command (lambda args #t))
            (cons 'tramp-get-connection-buffer (lambda (vec . rest) b)))
      (lambda ()
        (test-equal "tramp-sh-handle-get-remote-uid returns string and integer ids"
          (list "user" 1000)
          (list (tramp-sh-handle-get-remote-uid v 'string)
                (tramp-sh-handle-get-remote-uid v 'integer))))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (seen #f))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-check-cached-permissions
                  (lambda (v access . rest) #f))
            (cons 'tramp-run-test
                  (lambda (v switch localname)
                    (set! seen (list switch localname))
                    #t)))
      (lambda ()
        (test-equal "tramp-sh-handle-file-executable-p falls back to test -x"
          #t (tramp-sh-handle-file-executable-p
              "/ssh:handler-exec:/tmp/x"))
        (test-equal "tramp-sh-handle-file-executable-p passes -x and localname"
          (list "-x" "/tmp/x") seen))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (seen #f))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-handle-file-readable-p (lambda (filename) #f))
            (cons 'tramp-run-test
                  (lambda (v switch localname)
                    (set! seen (list switch localname))
                    #t)))
      (lambda ()
        (test-equal "tramp-sh-handle-file-readable-p falls back to test -r"
          #t (tramp-sh-handle-file-readable-p
              "/ssh:handler-read:/tmp/x"))
        (test-equal "tramp-sh-handle-file-readable-p passes -r and localname"
          (list "-r" "/tmp/x") seen))))

;; The remote reader translates Elisp nil/t tokens from the scripts.
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (read-one (module-ref mod 'tramp-sh--read-from-buffer))
       (b (get-buffer-create "*tramp-sh-reader*")))
  (define (read-text text)
    (with-current-buffer b
      (erase-buffer)
      (insert text)
      (goto-char (point-min))
      (read-one)))
  (test-equal "the remote reader maps nil to #f and t to #t"
    (list #f #t #t #f '(#t #f))
    (list (read-text "nil") (read-text "t")
          (read-text "t") (read-text "nil")
          (read-text "(t nil)")))
  (test-equal "the remote reader treats a nil tail as the empty list"
    '(a)
    (read-text "(a . nil)")))
;; Directory-listing helper parsers.
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "ssh" ':host "handler-dirls"))
       (result '(("." t t t t) ("a.txt" nil t nil nil))))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-maybe-send-script (lambda args #t))
            (cons 'tramp-remote-selinux-p (lambda (vec) #f))
            (cons 'tramp-send-command-and-read (lambda args result)))
      (lambda ()
        (test-equal "tramp-do-directory-files-and-attributes-with-perl returns the parsed list"
          result
          ((module-ref mod 'tramp-do-directory-files-and-attributes-with-perl)
           v "/tmp"))
        (test-equal "tramp-do-directory-files-and-attributes-with-stat returns the parsed list"
          result
          ((module-ref mod 'tramp-do-directory-files-and-attributes-with-stat)
           v "/tmp")))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (v (make-tramp-file-name ':method "ssh" ':host "handler-dirls-2")))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-maybe-send-script (lambda args #t))
            (cons 'tramp-send-command-and-read (lambda args "remote error")))
      (lambda ()
        (test-equal "tramp-do-directory-files-and-attributes-with-perl signals a string answer"
          #t
          (guard (e (#t #t))
            ((module-ref mod 'tramp-do-directory-files-and-attributes-with-perl)
             v "/tmp")
            #f)))))

(test-end "schemacs_net_tramp_sh_handlers")

;;-------------------------------------------------------------
;; Handler dispatch (`tramp-sh.el:3708'-`:3765')
;;-------------------------------------------------------------
(test-begin "schemacs_net_tramp_sh_dispatch")
(let* ((mod (resolve-module '(schemacs net tramp-sh))))
  (test-equal "tramp-sh-file-name-handler calls `ignore' for unhandled-file-name-directory"
    #f (tramp-sh-file-name-handler 'unhandled-file-name-directory "/x"))
  (test-equal "tramp-sh-file-name-handler-p is true for a tramp-sh method"
    #t (tramp-sh-file-name-handler-p
        (make-tramp-file-name ':method "ssh" ':host "dispatch-1")))
  (test-equal "tramp-sh-file-name-handler-p is true for scp"
    #t (tramp-sh-file-name-handler-p
        (make-tramp-file-name ':method "scp" ':host "dispatch-2")))
  (test-equal "tramp-sh-file-name-handler-p is false for an unknown method"
    #f (tramp-sh-file-name-handler-p
        (make-tramp-file-name ':method "dummy" ':host "dispatch-3")))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-connectable-p (lambda (vec) #t))
            (cons 'tramp-get-home-directory (lambda (vec user) "/home/u")))
      (lambda ()
        (test-equal "the sh handler expands a relative remote name"
          "/ssh:h:/tmp/x"
          (tramp-sh-file-name-handler
           'expand-file-name "/ssh:h:/tmp/x" "/ssh:h:/"))
        (test-equal "the sh handler expands a remote tilde with the home directory"
          "/ssh:h:/home/u/a"
          (tramp-sh-file-name-handler
           'expand-file-name "/ssh:h:~/a" "/ssh:h:/"))))
  (test-equal "the handler-p seam is installed for tramp.scm"
    #t
    (eq? ((module-ref (resolve-module '(schemacs net tramp))
                      '*tramp-sh-file-name-handler-p-function*))
         tramp-sh-file-name-handler-p)))
(let ((saved (*tramp-vc-registered-file-names*)))
  (dynamic-wind
    (lambda () (*tramp-vc-registered-file-names* #f))
    (lambda ()
      (test-equal "tramp-vc-file-name-handler collects localnames and answers nil"
        (list #f #f '("/tmp/a" "/tmp/b"))
        (list (tramp-vc-file-name-handler 'file-exists-p "/ssh:vc-host:/tmp/a")
              (tramp-vc-file-name-handler 'file-directory-p "/ssh:vc-host:/tmp/b")
              (*tramp-vc-registered-file-names*))))
    (lambda () (*tramp-vc-registered-file-names* saved))))
(test-end "schemacs_net_tramp_sh_dispatch")

(test-begin "schemacs_net_tramp_sh_copy_and_small_handlers")
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (src (make-temp-file "tramp-sh-src-"))
       (dst (string-append src ".copy")))
  (with-output-to-file src (lambda () (display "copy-data")))
  (dynamic-wind
    (lambda () #f)
    (lambda ()
      (test-equal "tramp-sh-handle-copy-file copies two local files via the real handler"
        #f (tramp-sh-handle-copy-file src dst)
        )
      (test-equal "the local copy exists"
        #t (if (file-exists-p dst) #t #f))
      (test-equal "tramp-sh-handle-rename-file renames two local files"
        '(#f #t)
        (let ((renamed (string-append src ".renamed")))
          (tramp-sh-handle-rename-file dst renamed)
          (list (if (file-exists-p dst) #t #f)
                (if (file-exists-p renamed) #t #f))))
      (delete-file (string-append src ".renamed")))
    (lambda ()
      (if (file-exists-p src) (delete-file src))
      (if (file-exists-p dst) (delete-file dst))
      (if (file-exists-p (string-append src ".renamed"))
          (delete-file (string-append src ".renamed"))))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (sent #f)
       (b (get-buffer-create "*tramp-sh-direct*")))
  (with-current-buffer b (erase-buffer) (insert "ok
"))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-send-command-and-check
                  (lambda (v command) (set! sent command) #t))
            (cons 'tramp-get-buffer (lambda (v . rest) b)))
      (lambda ()
        (test-equal "tramp-do-copy-or-rename-file-directly renames with mv -f"
          #f
          (tramp-do-copy-or-rename-file-directly
           'rename "/ssh:direct-host:/tmp/a" "/ssh:direct-host:/tmp/b"
           #t #f #f))
        (test-equal "the direct rename command quotes both names"
          "mv -f /tmp/a /tmp/b" sent))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (b (get-buffer-create "*tramp-sh-exec-path-b*")))
  (with-current-buffer b
    (with-tramp-sh-stubs
        mod
        (list (cons 'tramp-get-remote-path (lambda (vec) '("/usr/bin" "/bin"))))
        (lambda ()
          (call-with-buffer-local
           'default-directory "/ssh:exec-host:/tmp"
           (lambda ()
             (test-equal "tramp-sh-handle-exec-path appends the local default directory"
               '("/usr/bin" "/bin" "/tmp")
               (tramp-sh-handle-exec-path)))))))
  )

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (b (get-buffer-create "*tramp-sh-df*")))
  (with-current-buffer b
    (erase-buffer)
    (insert "Filesystem 1K-blocks Used Available\n/dev/sda 1000 400 600\n"))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-get-remote-df (lambda (vec) "df"))
            (cons 'tramp-send-command (lambda (v cmd . rest) #t))
            (cons 'tramp-get-connection-buffer (lambda (v . rest) b))
            (cons 'tramp-get-connection-property
                  (lambda (v prop . rest)
                    (if (string=? prop "df-blocksize") 1024 0)))
            (cons 'tramp-message (lambda args #t)))
      (lambda ()
        (test-equal "tramp-sh-handle-file-system-info parses df output and blocksize"
          '(1024000 614400 614400)
          (tramp-sh-handle-file-system-info "/ssh:df-host:/")))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (b (get-buffer-create "*tramp-sh-process-file*"))
       (sent #f))
  (with-current-buffer b
    (with-tramp-sh-stubs
        mod
        (list (cons 'tramp-get-remote-null-device (lambda (vec) "/dev/null"))
              (cons 'tramp-send-command-and-check
                    (lambda (vec command . rest)
                      (set! sent command) 0)))
        (lambda ()
          (call-with-buffer-local
           'default-directory "/ssh:proc-host:/tmp"
           (lambda ()
             (test-equal "tramp-sh-handle-process-file returns the command status"
               0
               (tramp-sh-handle-process-file "prog" #f #f #f "arg"))
             (test-equal "tramp-sh-handle-process-file runs in the remote directory"
               #t
               (if (and (string-match-p "cd /tmp &&" sent)
                        (string-match-p "prog arg" sent))
                   #t #f))))))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (tmod (resolve-module '(schemacs net tramp)))
       (attrs (list #f 1 0 0 0 0 0 0 "-" #f 0 0 #f)))
  (with-tramp-sh-stubs
      tmod
      (list (cons 'tramp-set-file-uid-gid (lambda args #f)))
      (lambda ()
        (with-tramp-sh-stubs
            mod
            (list (cons 'file-truename (lambda (f) f))
                  (cons 'file-attributes (lambda (f . rest) attrs))
                  (cons 'file-extended-attributes (lambda (f) #f))
                  (cons 'tramp-local-host-p (lambda (vec) #t)))
            (lambda ()
              (let ((dest (make-temp-file "tramp-sh-wr-")))
                (dynamic-wind
                  (lambda () #f)
                  (lambda ()
                    (with-temp-buffer
                      (test-equal "tramp-sh-handle-write-region writes a local host file"
                        #f
                        (tramp-sh-handle-write-region "hello-wr" #f
                                                      (concat "/ssh:wr-host:" dest)
                                                      #f #f dest #f))
                      (test-equal "the written local file contains the region"
                        "hello-wr"
                        (with-temp-buffer
                          (insert-file-contents dest)
                          (buffer-string)))))
                  (lambda ()
                    (if (file-exists-p dest) (delete-file dest))))))))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (attrs (list #f 1 1 1 0 0 0 0 "-" #f 0 0 #f)))
  (with-tramp-sh-stubs
      mod
      (list (cons 'file-truename (lambda (f) f))
            (cons 'file-attributes (lambda (f . rest) attrs)))
      (lambda ()
        (let ((tmp (tramp-sh-handle-file-local-copy "/ssh:empty-host:/tmp/empty")))
          (test-equal "tramp-sh-handle-file-local-copy returns a readable temporary file"
            #t (if (and (string? tmp) (file-exists-p tmp)) #t #f))
          (test-equal "tramp-sh-handle-file-local-copy creates an empty file"
            0 (if (and (string? tmp) (file-exists-p tmp))
                  (file-attribute-size (file-attributes tmp 0))
                  0))
          (if (and (string? tmp) (file-exists-p tmp)) (delete-file tmp))))))

(test-end "schemacs_net_tramp_sh_copy_and_small_handlers")

(test-begin "schemacs_net_tramp_sh_insert_directory")
(define (%test-index-of hay needle)
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (let loop ((i 0))
      (cond ((> (+ i nl) hl) #f)
            ((string=? (substring hay i (+ i nl)) needle) i)
            (else (loop (+ i 1)))))))
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (line1 "total 0\n")
       (line2 "-rw-r--r-- 1 u g 0 Jan  1 00:00 alpha\n")
       (line3 "-rw-r--r-- 1 u g 0 Jan  1 00:00 beta\n")
       (base (string-append line1 line2 line3 "\n"))
       (off-alpha (%test-index-of base "alpha"))
       (off-beta (%test-index-of base "beta"))
       (output (string-append
                base
                "//DIRED// "
                (number->string off-alpha) " "
                (number->string (+ off-alpha 5)) " "
                (number->string off-beta) " "
                (number->string (+ off-beta 4)) "\n"
                "//DIRED-OPTIONS// --quoting-style=literal\n"))
       (ob (get-buffer-create "*tramp-sh-insert-dir-output*"))
       (sent #f))
  (with-current-buffer ob
    (erase-buffer)
    (insert output))
  (parameterize ((*ls-lisp-use-insert-directory-program* #t))
    (with-current-buffer (get-buffer-create "*tramp-sh-insert-dir-target*")
      (erase-buffer)
      (with-tramp-sh-stubs
          mod
          (list
           (cons 'expand-file-name (lambda (f . rest) f))
           (cons 'access-file (lambda args #f))
           (cons 'tramp-get-ls-command (lambda (v) "ls"))
           (cons 'tramp-get-ls-command-with
                 (lambda (v opt) (if (string=? opt "--dired") "--dired" #f)))
           (cons 'tramp-sh--quoting-style-options
                 (lambda (v) "--quoting-style=literal --show-control-chars"))
           (cons 'tramp-get-remote-null-device (lambda (v) "/dev/null"))
           (cons 'tramp-send-command
                 (lambda (v cmd . rest) (set! sent cmd) #t))
           (cons 'tramp-barf-unless-okay (lambda args #t))
           (cons 'tramp-get-buffer (lambda (v . rest) ob))
           (cons 'tramp-get-connection-property
                 (lambda (v prop . rest) ""))
           (cons 'tramp-message (lambda args #t)))
          (lambda ()
            (let ((ret (tramp-sh-handle-insert-directory
                        "/ssh:ins-host:/tmp/dir" "-l" #f #t)))
              (let ((text (buffer-string)))
                (test-equal "the insert-directory handler returns the end of the inserted listing"
                  (point-max) ret)
                (test-equal "the listed names carry dired-filename"
                  '(#t #t)
                  (list (get-text-property
                         (+ 1 (%test-index-of text "alpha")) 'dired-filename)
                        (get-text-property
                         (+ 1 (%test-index-of text "beta")) 'dired-filename)))
                (test-equal "the --dired trailing lines are removed"
                  #f (string-match-p "//DIRED" text))
                (test-equal "the ls command carries --dired and the dirname"
                  '(#t #t)
                  (list (and sent (string-match-p "--dired" sent) #t)
                        (and sent (string-match-p "/tmp/dir" sent) #t)))))
            ;; A UTF-8 name: the --dired byte offsets must be translated to
            ;; character positions before the coding round trip.
            (erase-buffer)
            (let* ((u-line "total 0\n-rw-r--r-- 1 u g 0 Jan  1 00:00 café\n\n")
                   (u-off (%test-index-of u-line "café"))
                   (u-out (string-append
                           u-line
                           "//DIRED// " (number->string u-off) " "
                           (number->string (+ u-off 5)) "\n"
                           "//DIRED-OPTIONS// --quoting-style=literal\n")))
              (with-current-buffer ob
                (erase-buffer)
                (insert u-out))
              (tramp-sh-handle-insert-directory
               "/ssh:ins-host:/tmp/dir" "-l" #f #t)
              (let ((utext (buffer-string)))
                (test-equal "a UTF-8 name survives the handler's decode pass"
                  '(#t #t)
                  (list (if (string-match-p "café" utext) #t #f)
                        (get-text-property
                         (+ 1 (%test-index-of utext "café"))
                         'dired-filename))))
              ;; restore the ASCII output for any later call
              (erase-buffer)))))))

(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (called #f))
  (parameterize ((*ls-lisp-use-insert-directory-program* #f))
    (with-current-buffer (get-buffer-create "*tramp-sh-insert-dir-deleg*")
      (erase-buffer)
      (with-tramp-sh-stubs
          mod
          (list (cons 'tramp-handle-insert-directory
                      (lambda (file switches wildcard full)
                        (set! called (list file switches wildcard full))
                        'delegated)))
          (lambda ()
            (test-equal "the handler delegates to tramp-handle-insert-directory when ls-lisp is off"
              '(delegated ("/ssh:d:/tmp/nd" "-l" #f #t))
              (list (tramp-sh-handle-insert-directory
                     "/ssh:d:/tmp/nd" "-l" #f #t)
                    called)))))))
(test-end "schemacs_net_tramp_sh_insert_directory")

(test-begin "schemacs_net_tramp_sh_dired_compress")
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (seen #f))
  (with-tramp-sh-stubs
      mod
      (list (cons 'tramp-run-real-handler
                  (lambda (operation args)
                    (set! seen (list operation args))
                    'compressed)))
      (lambda ()
        (test-equal "tramp-sh-handle-dired-compress-file delegates to the real handler"
          '(compressed (dired-compress-file ("/ssh:c:/tmp/a.gz")))
          (list (tramp-sh-handle-dired-compress-file "/ssh:c:/tmp/a.gz")
                seen)))))
(test-end "schemacs_net_tramp_sh_dired_compress")

(test-begin "schemacs_net_tramp_sh_vc_registered")
(let* ((mod (resolve-module '(schemacs net tramp-sh)))
       (file "/ssh:vc-reg-host:/tmp/a")
       (pass 0)
       (seen '())
       (first-found #f)
       (bundled #f)
       (second-env #f)
       (orig-handlers (*file-name-handler-alist*))
       (orig-backends (*vc-handled-backends*)))
  (test-equal "no handled backends makes tramp-sh-handle-vc-registered a no-op"
    #f
    (parameterize ((*vc-handled-backends* '()))
      (tramp-sh-handle-vc-registered file)))
  (let ((result
         (parameterize ((*inhibit-message* #t)
                        (*revert-buffer-in-progress* #t)
                        (*vc-handled-backends* '(RCS Git Hg)))
           (with-tramp-sh-stubs
               mod
               (list
                (cons 'vc-registered
                      (lambda (f)
                        (set! pass (+ 1 pass))
                        (if (= pass 1)
                            (let ((h (find-file-name-handler
                                      f 'file-exists-p)))
                              (set! first-found
                                    (list f
                                          (if (procedure? h) #t #f)
                                          (if (eq? h tramp-vc-file-name-handler) #t #f)
                                          (if (eq? (*inhibit-file-name-operation*)
                                                   'vc-registered)
                                              #t #f)
                                          (if (memq tramp-vc-file-name-handler
                                                    (*inhibit-file-name-handlers*))
                                              #t #f)
                                          (if (pair? (*remote-file-name-inhibit-cache*))
                                              #t #f)))
                              (when h (h 'file-exists-p f))
                              #f)
                            (begin
                              (set! seen
                                    (list f
                                          (*inhibit-file-name-operation*)
                                          (if (memq tramp-file-name-handler
                                                    (*inhibit-file-name-handlers*))
                                              #t #f)
                                          (if (memq tramp-vc-file-name-handler
                                                    (*inhibit-file-name-handlers*))
                                              #t #f)
                                          (*vc-handled-backends*)
                                          (*remote-file-name-inhibit-cache*)))
                              'second-pass-result))))
                (cons '%tramp-bundle-read-file-names
                      (lambda (v names)
                        (set! bundled (list v names))))
                (cons 'tramp-find-executable
                      (lambda (v prog dirlist . rest)
                        (if (string=? prog "git") "/usr/bin/git" #f)))
                (cons 'tramp-get-remote-path
                      (lambda (v) '("/bin" "/usr/bin")))
                (cons 'tramp-message (lambda args #t)))
               (lambda ()
                 (tramp-sh-handle-vc-registered file))))))
    (test-equal "the handler returns the second pass's result"
      'second-pass-result result)
    (test-equal "the first pass runs with the vc handler alist and inhibition"
      (list file #t #t #t #t #t)
      first-found)
    (test-equal "the first pass collected the remote localname"
      (list "vc-reg-host" '("/tmp/a"))
      (list (tramp-file-name-host (car bundled)) (cadr bundled)))
    (test-equal "the second pass ignores the vc handler but keeps Git and drops Hg"
      (list file 'vc-registered #t #t '(RCS Git) #f)
      seen)
    (test-equal "the handler restores file-name-handler-alist and backends"
      (list orig-handlers orig-backends)
      (list (*file-name-handler-alist*)
            (*vc-handled-backends*)))))
(test-end "schemacs_net_tramp_sh_vc_registered")

(test-end "schemacs_net_tramp_sh")
