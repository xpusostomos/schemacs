(define-library (schemacs eshell em-tramp)
  ;; GNU Emacs's `lisp/eshell/em-tramp.el' in file order.
  ;;
  ;; Named departures:
  ;;   * `tramp-default-host' is the starred `define-custom' parameter
  ;;     `*tramp-default-host*' in `(schemacs net tramp)' and is read by
  ;;     calling it.
  ;;   * `eshell-complete-host-reference' is imported from
  ;;     `(schemacs eshell em-unix)' because hooks here hold procedures,
  ;;     not symbols resolved through an obarray; Emacs adds the symbol
  ;;     to `pcomplete-try-first-hook'.
  ;;   * The `eshell/su', `eshell/sudo' and `eshell/doas' commands are
  ;;     registered in `(schemacs eshell esh-util)'s alias-function
  ;;     registry, this tree's stand-in for Emacs's obarray lookup of
  ;;     `eshell/NAME' functions.

  (import
    (scheme base)
    (only (guile) throw)
    (only (schemacs custom) defgroup)
    (only (schemacs subr) add-hook)
    (only (schemacs buffer) default-directory)
    (only (schemacs files) expand-file-name file-local-name)
    (only (schemacs fns) string-equal %substring)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs editfns) format)
    (only (schemacs symbol-props) put)
    (only (schemacs pcomplete) *pcomplete-try-first-hook*)
    (only (schemacs eshell esh-util) eshell-register-alias-function!)
    (only (schemacs eshell esh-module) eshell-using-module)
    (only (schemacs eshell esh-opt) eshell-eval-using-options)
    (only (schemacs eshell esh-cmd)
          eshell-parse-command eshell-complex-commands
          set!eshell-complex-commands)
    (only (schemacs eshell em-unix) eshell-complete-host-reference)
    (only (schemacs net tramp) *tramp-default-host*))

  (export eshell-tramp-initialize
          eshell/su eshell/sudo eshell/doas
          eshell--method-wrap-directory)

  (begin

    (defgroup eshell-tramp ()
      "This module defines commands that use Tramp in a way that is
not transparent to the user.  So far, this includes only the
built-in su, sudo and doas commands, which are not compatible
with the full, external su, sudo, and doas commands, and
require the user to understand how to use the Tramp sudo
method."
      :tag "Tramp Eshell features"
      :group 'eshell-module)

    (define (eshell-tramp-initialize)   ;Called from `eshell-mode' via intern-soft!
      "Initialize the Tramp-using commands code."
      (when (eshell-using-module 'eshell-cmpl)
        (add-hook *pcomplete-try-first-hook*
                  eshell-complete-host-reference #f #t))
      (set!eshell-complex-commands
       (append '("su" "sudo" "doas")
               (or (eshell-complex-commands) '())))
      #f)

    (define (eshell/su . args)
      "Alias \"su\" to call Tramp.

Uses the system su through Tramp's su method."
      (eshell-eval-using-options
       "su" args
       '((#\h "help" #f #f "show this usage screen")
         (#\l "login" #f login "provide a login environment")
         (#\space #f #f login "provide a login environment")
         :usage "[- | -l | --login] [USER]
Become another USER during a login session.")
       (throw 'eshell-replace-command
              (let ((user "root")
                    (host (or (file-remote-p (default-directory) 'host)
                              (*tramp-default-host*)))
                    (dir (file-local-name (expand-file-name (default-directory))))
                    (prefix (file-remote-p (default-directory))))
                (for-each (lambda (arg)
                            (if (string-equal arg "-")
                                (set! login #t)
                                (set! user arg)))
                          args)
                (when login (set! dir "~/"))
                (if (and prefix
                         (or
                          (not (string-equal
                                "su" (file-remote-p (default-directory) 'method)))
                          (not (string-equal
                                user (file-remote-p (default-directory) 'user)))))
                    (eshell-parse-command
                     "cd" (list (format "%s|su:%s@%s:%s"
                                        (%substring prefix 0 -1) user host dir)))
                  (eshell-parse-command
                   "cd" (list (format "/su:%s@%s:%s" user host dir))))))))

    (put 'eshell/su 'eshell-no-numeric-conversions #t)

    (define (eshell--method-wrap-directory directory method . rest)
      "Return DIRECTORY as accessed by a Tramp METHOD for USER."
      (let ((user (or (and (pair? rest) (car rest)) "root"))
            (dir (file-local-name (expand-file-name directory)))
            (prefix (file-remote-p directory))
            (host (or (file-remote-p directory 'host)
                      (*tramp-default-host*)))
            (rmethod (file-remote-p directory 'method))
            (ruser (file-remote-p directory 'user)))
        (if (and prefix (or (not (string-equal rmethod method))
                            (not (string-equal ruser user))))
            (format "%s|%s:%s@%s:%s"
                    (%substring prefix 0 -1) method user host dir)
            (format "/%s:%s@%s:%s" method user host dir))))

    (define (eshell/sudo . args)
      "Alias \"sudo\" to call Tramp.

Uses the system sudo through Tramp's sudo method."
      (eshell-eval-using-options
       "sudo" args
       '((#\h "help" #f #f "show this usage screen")
         (#\u "user" #t user "execute a command as another USER")
         (#\s "shell" #f shell "start a shell instead of executing COMMAND")
         :show-usage
         :parse-leading-options-only
         :usage "[(-u | --user) USER] (-s | --shell) | COMMAND
Execute a COMMAND as the superuser or another USER.")
       (let ((dir (eshell--method-wrap-directory (default-directory) "sudo" user)))
         (throw 'eshell-replace-command
                (if shell
                    (eshell-parse-command "cd" (list dir))
                    (list 'let
                          (list (list 'default-directory dir))
                          (list 'eshell-named-command
                                (list 'quote (car args))
                                (list 'quote (cdr args)))))))))

    (put 'eshell/sudo 'eshell-no-numeric-conversions #t)

    (define (eshell/doas . args)
      "Call Tramp's doas method with ARGS.

Uses the system doas through Tramp's doas method."
      (eshell-eval-using-options
       "doas" args
       '((#\h "help" #f #f "show this usage screen")
         (#\u "user" #t user "execute a command as another USER")
         (#\s "shell" #f shell "start a shell instead of executing COMMAND")
         :show-usage
         :parse-leading-options-only
         :usage "[(-u | --user) USER] (-s | --shell) | COMMAND
Execute a COMMAND as the superuser or another USER.")
       (let ((dir (eshell--method-wrap-directory (default-directory) "doas" user)))
         (throw 'eshell-replace-command
                (if shell
                    (eshell-parse-command "cd" (list dir))
                    (list 'let
                          (list (list 'default-directory dir))
                          (list 'eshell-named-command
                                (list 'quote (car args))
                                (list 'quote (cdr args)))))))))

    (put 'eshell/doas 'eshell-no-numeric-conversions #t)

    (eshell-register-alias-function! "su" eshell/su 'eshell-tramp)
    (eshell-register-alias-function! "sudo" eshell/sudo 'eshell-tramp)
    (eshell-register-alias-function! "doas" eshell/doas 'eshell-tramp)))
