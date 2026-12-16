;; Tests for `(schemacs eshell esh-ext)': GNU Emacs's
;; `lisp/eshell/esh-ext.el'.  Expectations were measured on Emacs 31.1
;; (`emacs -Q --batch`) where the installed binary has the same code;
;; the remainder is read from GITE's Emacs 32 source.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs custom) define-custom)
        (only (schemacs subr)
              with-temp-buffer error-message-string)
        (only (schemacs buffer) hook-value)
        (only (schemacs hook-table) register-hook! unregister-hook!)
        (only (schemacs files)
              make-temp-file with-temp-file delete-file delete-directory make-directory
              file-name-quote file-name-quoted-p file-name-unquote
              *exec-suffixes*)
        (only (schemacs fileio) set-file-modes expand-file-name)
        (only (schemacs editfns) insert)
        (only (schemacs fns) nth)
        (only (schemacs symbol-props) get)
        (only (schemacs eshell esh-util)
              eshell-path-env-list set!eshell-path-env-list
              eshell-get-path eshell-set-path eshell-stringify-list)
        (only (schemacs eshell esh-ext)
              eshell-ext-load-hook
              *eshell-binary-suffixes* *eshell-force-execution*
              *eshell-windows-shell-file*
              *eshell-interpreter-alist* eshell-alternate-command-hook
              *eshell-command-interpreter-max-length*
              *eshell-explicit-command-char*
              *eshell-explicit-remote-commands*
              eshell--local-prefix
              eshell-search-path eshell-ext-initialize
              eshell-explicit-command--which eshell-explicit-command
              eshell-quoted-file-command--which eshell-quoted-file-command
              eshell-remote-command eshell-connection-local-command
              eshell-external-command--which eshell-external-command
              eshell/addpath eshell-script-interpreter
              eshell-find-interpreter))

(test-begin "schemacs_eshell_esh_ext")

;;------------------------------------------------------------------
;; a fixture directory: executable, plain, suffixed, a script, a dir
;;------------------------------------------------------------------

(define %dir (make-temp-file "esh-ext-dir-" #t))

(define (put-file name text)
  (with-temp-file (expand-file-name name %dir)
    (insert text)))

(define (path name)
  (expand-file-name name %dir))

(put-file "plain" "not executable\n")
(put-file "exec" "plain executable\n")
(set-file-modes (path "exec") #o755)
(put-file "prog.sh" "#!/bin/sh\necho hi\n")
(set-file-modes (path "prog.sh") #o755)
(put-file "suffixed" "plain sufficed file\n")
(set-file-modes (path "suffixed") #o755)
(put-file "script" "#!/bin/sh -e -x\necho hi\n")
(set-file-modes (path "script") #o755)
(put-file "noshebang" "echo hi\n")
(set-file-modes (path "noshebang") #o755)
(put-file "empty" "")
(set-file-modes (path "empty") #o755)
(put-file "shebang-only" "#!/bin/sh\n")
(set-file-modes (path "shebang-only") #o755)
(make-directory (path "sub"))

;;------------------------------------------------------------------
;; options and variables
;;------------------------------------------------------------------

(test-equal "local prefix" "/local:" eshell--local-prefix)
(test-equal "command interpreter max length"
            (*eshell-command-interpreter-max-length*) 256)
(test-equal "explicit command char" #\* (*eshell-explicit-command-char*))
(test-equal "explicit remote commands" #t
            (*eshell-explicit-remote-commands*))
(test-equal "force execution default" #f (*eshell-force-execution*))
(test-equal "windows shell file default" #f (*eshell-windows-shell-file*))
(test-equal "interpreter alist default" '() (*eshell-interpreter-alist*))
(test-equal "binary suffixes default" '("") (*eshell-binary-suffixes*))
(test-equal "binary suffixes from exec-suffixes"
            (*exec-suffixes*) (*eshell-binary-suffixes*))
(test-equal "ext load hook is a parameter" '()
            (eshell-ext-load-hook))
(test-equal "alternate command hook is a parameter" '()
            (eshell-alternate-command-hook))

;;------------------------------------------------------------------
;; eshell-search-path
;;------------------------------------------------------------------

(with-temp-buffer
  (set!eshell-path-env-list (list %dir))
  (parameterize ((*eshell-binary-suffixes* (list ""))
                 (*eshell-force-execution* #f))
    (test-equal "search path finds executable" (path "exec")
                (eshell-search-path "exec"))
    (test-equal "search path ignores non-executable" #f
                (eshell-search-path "plain"))
    (test-equal "search path ignores directories" #f
                (eshell-search-path "sub"))
    (test-equal "search path leaves absolute names alone" "/no/such/abs"
                (eshell-search-path "/no/such/abs")))
  (parameterize ((*eshell-binary-suffixes* (list ".sh"))
                 (*eshell-force-execution* #f))
    (test-equal "search path tries suffixes" (path "prog.sh")
                (eshell-search-path "prog")))
  (parameterize ((*eshell-binary-suffixes* (list ""))
                 (*eshell-force-execution* #t))
    (test-equal "force execution accepts readable file" (path "plain")
                (eshell-search-path "plain"))))

;;------------------------------------------------------------------
;; eshell-external-command--which and explicit commands
;;------------------------------------------------------------------

(with-temp-buffer
  (set!eshell-path-env-list (list %dir))
  (parameterize ((*eshell-binary-suffixes* (list "")))
    (test-equal "which finds executable" (path "exec")
                (eshell-external-command--which "exec"))
    (test-equal "which reports misses"
                (format #f "no miss in (~a)" %dir)
                (guard (e (else (error-message-string e)))
                  (eshell-external-command--which "miss")))
    (test-equal "explicit command ignores non-star" #f
                (eshell-explicit-command "exec" '()))
    (test-equal "explicit command ignores a lone star" #f
                (eshell-explicit-command "*" '()))
    (test-equal "explicit which" (path "exec")
                (eshell-explicit-command--which "*exec"))
    (test-equal "explicit which non-star" #f
                (eshell-explicit-command--which "exec"))
    (test-equal "explicit not found message"
                "bogus: external command not found"
                (guard (e (else (error-message-string e)))
                  (eshell-explicit-command "*bogus" '())))
    (parameterize ((*eshell-interpreter-alist*
                    (list (cons ".*"
                                (lambda (file . args) (list file args))))))
      (test-equal "explicit command runs the interpreter"
                  (list (path "exec") (list "hi"))
                  (eshell-explicit-command "*exec" '("hi")))
      (test-equal "quoted file command runs the interpreter"
                  (list (path "exec") (list "hi"))
                  (eshell-quoted-file-command
                   (file-name-quote (path "exec")) '("hi")))
      (test-equal "quoted file command ignores unquoted" #f
                  (eshell-quoted-file-command "exec" '())))
    (test-equal "quoted which" (path "exec")
                (eshell-quoted-file-command--which
                 (file-name-quote (path "exec"))))
    (test-equal "quoted which unquoted" #f
                (eshell-quoted-file-command--which "exec"))
    (parameterize ((*eshell-explicit-command-char* #\@))
      (test-equal "changed explicit char old char ignored" #f
                  (eshell-explicit-command "*exec" '()))
      (test-equal "changed explicit char new char used" (path "exec")
                  (eshell-explicit-command--which "@exec")))
    (test-equal "which-function properties are procedures"
                (list #t #t)
                (map (lambda (sym)
                       (procedure?
                        (get sym 'eshell-which-function)))
                     (list 'eshell-explicit-command
                           'eshell-quoted-file-command)))))

;;------------------------------------------------------------------
;; eshell-script-interpreter and eshell-find-interpreter
;;------------------------------------------------------------------

(test-equal "script interpreter with args"
            (list "/bin/sh" "-e -x" (path "script"))
            (eshell-script-interpreter (path "script")))
(test-equal "script interpreter without args"
            (list "/bin/sh" (path "shebang-only"))
            (eshell-script-interpreter (path "shebang-only")))
(test-equal "script interpreter no shebang" #f
            (eshell-script-interpreter (path "noshebang")))
(test-equal "script interpreter empty file" #f
            (eshell-script-interpreter (path "empty")))
(test-equal "script interpreter directory" #f
            (eshell-script-interpreter (path "sub")))
(test-equal "script interpreter missing file" #f
            (eshell-script-interpreter (path "no-such-file")))

(test-equal "find interpreter plain executable"
            (list (path "exec"))
            (eshell-find-interpreter (path "exec") '()))
(test-equal "find interpreter script"
            (list "/bin/sh" "-e -x" (path "script"))
            (eshell-find-interpreter (path "script") '()))
(test-equal "find interpreter no-examine skips shebang"
            (list (path "script"))
            (eshell-find-interpreter (path "script") '() #t))
(test-equal "find interpreter rejects non-executable"
            (format #f "~a: Permission denied" (path "plain"))
            (guard (e (else (error-message-string e)))
              (eshell-find-interpreter (path "plain") '())))
(test-equal "find interpreter force execution accepts plain"
            (list (path "plain"))
            (parameterize ((*eshell-force-execution* #t))
              (eshell-find-interpreter (path "plain") '())))
(test-equal "find interpreter missing file message"
            "/no/such/file: command not found"
            (guard (e (else (error-message-string e)))
              (eshell-find-interpreter "/no/such/file" '())))
(test-equal "find interpreter alternate hook"
            (list (path "exec"))
            (parameterize ((eshell-alternate-command-hook
                           (list (lambda (file) (path "exec")))))
              (eshell-find-interpreter "/no/such/file" '())))

(parameterize ((eshell-alternate-command-hook '()))
  (test-equal "find interpreter function test"
              (list "myinterp" (path "exec"))
              (parameterize ((*eshell-interpreter-alist*
                              (list (cons (lambda (file args)
                                            (and (string=? file (path "exec"))
                                                 (equal? args '("hi")) #t))
                                          "myinterp"))))
                (eshell-find-interpreter (path "exec") '("hi"))))
  (test-equal "find interpreter regexp test"
              (list "reinterp" (path "exec"))
              (parameterize ((*eshell-interpreter-alist*
                              (list (cons "exec$" "reinterp"))))
                (eshell-find-interpreter (path "exec") '())))
  (test-equal "find interpreter invalid alist test"
              "Invalid interpreter-alist test"
              (guard (e (else (error-message-string e)))
                (parameterize ((*eshell-interpreter-alist*
                                (list (cons 42 "bad"))))
                  (eshell-find-interpreter (path "exec") '())))))

(with-temp-buffer
  (set!eshell-path-env-list (list %dir))
  (parameterize ((*eshell-binary-suffixes* (list "")))
    (test-equal "find interpreter relative name via path"
                (list (path "exec"))
                (eshell-find-interpreter "exec" '()))
    (test-equal "find interpreter relative script via path"
                (list "/bin/sh" "-e -x" (path "script"))
                (eshell-find-interpreter "script" '()))
    (test-equal "find interpreter relative miss"
                "miss: command not found"
                (guard (e (else (error-message-string e)))
                  (eshell-find-interpreter "miss" '())))))

;;------------------------------------------------------------------
;; eshell-connection-local-command / eshell-external-command
;;------------------------------------------------------------------

(parameterize ((*eshell-interpreter-alist*
                (list (cons ".*" (lambda (file . args)
                                   (list file args))))))
  (test-equal "connection local command stringifies and flattens"
              (list "somecmd" (list "a" "2" "x" "y"))
              (eshell-connection-local-command
               "somecmd" (list "a" 2 (list "x" "y"))))
  (test-equal "external command local"
              (list "somecmd" (list "a" "2"))
              (eshell-external-command "somecmd" (list "a" 2)))
  (test-equal "external command local prefix"
              (list "somecmd" (list "a"))
              (eshell-external-command "/local:somecmd" (list "a")))
  (test-equal "local prefix ignored when remote commands off"
              (list "/local:somecmd" (list "a"))
              (parameterize ((*eshell-explicit-remote-commands* #f))
                (eshell-external-command "/local:somecmd" (list "a"))))
  (test-equal "remote command helper"
              (list "somecmd" (list "a"))
              (eshell-remote-command "somecmd" (list "a"))))

(test-equal "local prefix alone is command not found"
            ": command not found"
            (guard (e (else (error-message-string e)))
              (eshell-external-command "/local:" '())))

;;------------------------------------------------------------------
;; eshell/addpath
;;------------------------------------------------------------------

(with-temp-buffer
  (set!eshell-path-env-list (list "/a" "/b"))
  (test-equal "addpath appends" "/a:/b:/c" (eshell/addpath "/c"))
  (test-equal "addpath append state" (list "/a" "/b" "/c")
              (eshell-path-env-list))
  (test-equal "addpath prepends" "/d:/a:/b:/c"
              (eshell/addpath "-b" "/d"))
  (test-equal "addpath prepend state" (list "/d" "/a" "/b" "/c")
              (eshell-path-env-list))
  (test-assert "addpath has no numeric conversions property"
               (get 'eshell/addpath 'eshell-no-numeric-conversions))
  (test-assert "addpath has filename arguments property"
               (get 'eshell/addpath 'eshell-filename-arguments)))

;;------------------------------------------------------------------
;; eshell-ext-initialize
;;------------------------------------------------------------------

(define %test-named-hook (make-parameter '()))

(register-hook! 'eshell-named-command-hook
                (lambda (sym) (%test-named-hook))
                (lambda (sym value) (%test-named-hook value))
                %test-named-hook)
(with-temp-buffer
  (eshell-ext-initialize)
  (test-equal "ext initialize adds local named-command hooks"
              (list eshell-explicit-command eshell-quoted-file-command)
              (hook-value %test-named-hook)))
(unregister-hook! 'eshell-named-command-hook)

;;------------------------------------------------------------------
;; cleanup
;;------------------------------------------------------------------

(delete-directory %dir #t)

(test-end "schemacs_eshell_esh_ext")
