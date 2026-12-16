(define-library (schemacs eshell em-basic)
  ;; GNU Emacs's `lisp/eshell/em-basic.el' in the file's order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters, read by calling.
  ;;   * `eshell-eval-using-options' option tables use Scheme characters
  ;;     (`#\n') and this tree's nil (`#f') in place of Elisp characters
  ;;     and `nil'.
  ;;   * `eshell/echo', `eshell/printnl', `eshell/listify', `eshell/umask'
  ;;     and `eshell/eshell-debug' are registered in the alias-function
  ;;     registry (esh-util) with the `eshell-basic' module symbol, since
  ;;     this tree has no obarray/`symbol-file' lookup.
  ;;   * `push`/`pop` on `eshell-debug-command` are parameter writes.

  (import
    (scheme base)
    (only (guile) logand lognot while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs data) string-to-number)
    (only (schemacs editfns) format)
    (only (schemacs core syntax-macros) when-e unless-e cond-e dolist)
    (only (schemacs core rx) rx)
    (only (schemacs core warnings) display-warning)
    (only (schemacs fns) %length concat mapcar symbol-name)
    (only (schemacs subr)
          flatten-tree delq intern)
    (only (schemacs search) string-match)
    (only (schemacs textprop) set-text-properties)
    (only (schemacs files)
          default-file-modes file-modes-symbolic-to-number)
    (only (schemacs fileio) set-default-file-modes)
    (only (schemacs symbol-props) put)
    (only (schemacs pcomplete) pcomplete-here register-pcomplete-function!)
    (only (schemacs eshell esh-util)
          eshell-stringify eshell-flatten-and-stringify *eshell-handle-errors*
          *eshell-debug-command* eshell-register-alias-function!)
    (only (schemacs eshell esh-io)
          eshell-print eshell-printn *eshell-ensure-newline-p*)
    (only (schemacs eshell esh-opt)
          eshell-eval-using-options))

  (export
   *eshell-plain-echo-behavior*
   eshell-echo eshell/echo eshell/printnl eshell/listify eshell/umask
   eshell/eshell-debug pcomplete/eshell-mode/eshell-debug)

  (begin

    (define (%nil? x)
      (or (not x) (null? x)))

    (defgroup eshell-basic ()
      "The \"basic\" code provides a set of convenience functions which
are traditionally considered shell builtins.  Since all of the
functionality provided by them is accessible through Lisp, they are
not really builtins at all, but offer a command-oriented way to do the
same thing."
      :tag "Basic shell commands"
      :group 'eshell-module)

    (define-custom *eshell-plain-echo-behavior* #f
      "If non-nil, `echo' tries to behave like an ordinary shell echo.
This comes at some detriment to Lisp functionality.  However, the Lisp
equivalent of `echo' can always be achieved by using `identity'."
      :type 'boolean
      :group 'eshell-basic)

    ;;--------------------------------------------------------------
    ;; Functions
    ;;--------------------------------------------------------------

    (define (eshell-echo args . rest)
      "Implementation code for a Lisp version of `echo'.
It returns a formatted value that should be passed to `eshell-print'
or `eshell-printn' for display."
      (let ((output-newline (if (pair? rest) (car rest) #f)))
        (if (*eshell-plain-echo-behavior*)
            (begin
              ;; If the output does not end in a newline, do not emit one.
              (*eshell-ensure-newline-p* #f)
              (concat (apply eshell-flatten-and-stringify args)
                      (if output-newline "\n" "")))
            (let ((value
                   (cond
                    ((= (%length args) 0) "")
                    ((= (%length args) 1) (car args))
                    (else
                     (mapcar
                      (lambda (arg)
                        (if (string? arg)
                            (begin
                              (set-text-properties 0 (%length arg) #f arg)
                              arg)
                            arg))
                      args)))))
              (if output-newline
                  (cond
                   ((string? value)
                    (concat value "\n"))
                   ((or (not value) (null? value) (pair? value))
                    (append (if (pair? value) value '()) (list "\n")))
                   (else
                    (concat (eshell-stringify value) "\n")))
                  value)))))

    (define (eshell/echo . args)
      "Implementation of `echo'.  See `eshell-plain-echo-behavior'."
      (eshell-eval-using-options
       "echo" args
       '((#\n #f (#f) output-newline
              "do not output the trailing newline")
         (#\N #f (#t) output-newline
              "terminate with a newline")
         (#\E #f #f _disable-escapes
              "don't interpret backslash escapes (default)")
         (#\h "help" #f #f
              "output this help screen")
         :preserve-args
         :usage "[OPTION]... [OBJECT]...")
       (if (*eshell-plain-echo-behavior*)
           (eshell-echo args
                        (if (not (%nil? output-newline))
                            (car output-newline)
                            #t))
         ;; In Emacs 28.1 and earlier, "-n" was used to add a newline to
         ;; non-plain echo in Eshell.  This caused confusion due to "-n"
         ;; generally having the opposite meaning for echo.  Retain this
         ;; compatibility for the time being.  For more info see bug#27361.
         (begin
           (when (equal? output-newline '(#f))
             (display-warning
              '(eshell echo)
              "To terminate with a newline, you should use -N instead."))
           (eshell-echo args output-newline)))))

    (put 'eshell/echo 'eshell-literal-result #t)

    (define (eshell/printnl . args)
      "Print out each of the arguments as strings, separated by newlines."
      (let ((elems (flatten-tree args)))
        (dolist (elem elems)
          (eshell-printn (eshell-stringify elem)))))

    (define (eshell/listify . args)
      "Return the argument(s) as a single list."
      (if (> (%length args) 1)
          args
          (if (or (not (car args)) (null? (car args)) (pair? (car args)))
              (car args)
              (list (car args)))))

    (define (eshell/umask . args)
      "Shell-like implementation of `umask'."
      (eshell-eval-using-options
       "umask" args
       '((#\S "symbolic" #f symbolic-p "display umask symbolically")
         (#\h "help" #f #f "display this usage message")
         :preserve-args
         :usage "[-S] [mode]")
       (cond
        ((pair? args)
         (let* ((mask (car args))
                (modes
                 (if (string? mask)
                     (if (string-match (rx bos (+ (any "0-7")) eos) mask)
                         (- #o777 (string-to-number mask 8))
                         (file-modes-symbolic-to-number
                          mask (default-file-modes)))
                     (- #o777 mask))))
           (set-default-file-modes modes)
           (eshell-print
            "Warning: umask changed for all new files created by Emacs.\n")))
        (symbolic-p
         (let ((mode (default-file-modes)))
           (eshell-printn
            (format "u=%s,g=%s,o=%s"
                    (concat (and (= (logand mode 64) 64) "r")
                            (and (= (logand mode 128) 128) "w")
                            (and (= (logand mode 256) 256) "x"))
                    (concat (and (= (logand mode 8) 8) "r")
                            (and (= (logand mode 16) 16) "w")
                            (and (= (logand mode 32) 32) "x"))
                    (concat (and (= (logand mode 1) 1) "r")
                            (and (= (logand mode 2) 2) "w")
                            (and (= (logand mode 4) 4) "x"))))))
        (else
         (eshell-printn (format "%03o" (logand (lognot (default-file-modes))
                                               #o777)))))
       #f))

    (put 'eshell/umask 'eshell-no-numeric-conversions #t)

    (define (eshell/eshell-debug . args)
      "A command for toggling certain debug variables."
      (eshell-eval-using-options
       "eshell-debug" args
       '((#\h "help" #f #f "display this usage message")
         :usage "[KIND]...
This command is used to aid in debugging problems related to Eshell
itself.  It is not useful for anything else.  The recognized `kinds'
are:

   error       stops Eshell from trapping errors
   form        shows command form manipulation in `*eshell last cmd*'
   process     shows process events in `*eshell last cmd*'")
       (if (pair? args)
           (dolist (kind args)
             (if (equal? kind "error")
                 (*eshell-handle-errors*
                  (not (*eshell-handle-errors*)))
                 (let ((kind-sym (intern kind)))
                   (if (memq kind-sym (*eshell-debug-command*))
                       (*eshell-debug-command*
                        (delq kind-sym (*eshell-debug-command*)))
                       (*eshell-debug-command*
                        (cons kind-sym (*eshell-debug-command*)))))))
         ;; Output the currently-enabled debug kinds.
         (begin
           (unless (*eshell-handle-errors*)
             (eshell-print "errors\n"))
           (dolist (kind (*eshell-debug-command*))
             (eshell-printn (symbol-name kind)))))
       #f))

    (define (pcomplete/eshell-mode/eshell-debug)
      "Completion for the `debug' command."
      (while (pcomplete-here '("error" "form" "process"))))

    (eshell-register-alias-function! "echo" eshell/echo 'eshell-basic)
    (eshell-register-alias-function! "printnl" eshell/printnl 'eshell-basic)
    (eshell-register-alias-function! "listify" eshell/listify 'eshell-basic)
    (eshell-register-alias-function! "umask" eshell/umask 'eshell-basic)
    (eshell-register-alias-function! "eshell-debug" eshell/eshell-debug
                                     'eshell-basic)
    (register-pcomplete-function! 'pcomplete/eshell-mode/eshell-debug
                                  pcomplete/eshell-mode/eshell-debug)))
