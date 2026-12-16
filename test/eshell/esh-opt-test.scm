;; Tests for `(schemacs eshell esh-opt)': GNU Emacs's `lisp/eshell/esh-opt.el'.
;;
;; Expected option-parsing answers were measured on Emacs 31.1 with the
;; same option tables; the nil values it prints as nil are this tree's
;; `#f', and a list value like `(nil)' is the one-element list `(#f)''.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) catch throw)
        (only (schemacs subr) error-message-string string-prefix-p)
        (only (schemacs eshell esh-opt)
              eshell-eval-using-options *eshell--args*
              *eshell-external-command-function*
              *eshell-search-path-function*
              eshell--get-option-symbols eshell--split-switch
              eshell--process-args eshell--set-option
              eshell--process-option eshell-show-usage eshell--do-opts))

(test-begin "schemacs_eshell_esh_opt")

;;------------------------------------------------------------------
;; the option-parsing macro
;;------------------------------------------------------------------

(define (mycmd . args)
  (eshell-eval-using-options
   "mycmd" args
   '((#\n #f (#f) output-newline "no newline")
     (#\N #f (#t) output-newline "newline")
     (#\E #f #f disable "disable")
     (#\h "help" #f #f "help")
     (#\l "long" #t long-val "takes a value")
     :usage "[OPTION]... OBJECT...")
   (list output-newline disable long-val args)))

(test-equal "a positional arg and -n"
  '((#f) #f #f ("a"))
  (mycmd "a" "-n"))

(test-equal "combined short options and an attached value"
  '((#t) #t "val" ("z"))
  (mycmd "-N" "-E" "-lval" "z"))

(test-equal "a long option with ="
  '(#f #f "xx" ("z"))
  (mycmd "--long=xx" "z"))

(test-equal "a long option taking the next argument"
  '(#f #f "val" ("z"))
  (mycmd "-l" "val" "z"))

(test-equal "a missing option argument at the end is nil"
  '(#f #f #f ())
  (mycmd "-l"))

(test-equal "a missing long option argument at the end is nil"
  '(#f #f #f ())
  (mycmd "--long"))

(test-equal "combined short options ending in a flag"
  '((#f) #t #f ("z"))
  (mycmd "-nE" "z"))

(test-equal "empty value after ="
  '(#f #f "" ("z"))
  (mycmd "--long=" "z"))

(test-equal "-- stops option parsing"
  '(#f #f #f ("-n" "z"))
  (mycmd "--" "-n" "z"))

(test-equal "an unknown short option signals"
  "mycmd: unrecognized option -q"
  (guard (e (else (error-message-string e)))
    (mycmd "-q")
    #f))

(test-equal "an unknown long option signals"
  "mycmd: unrecognized option --bogus"
  (guard (e (else (error-message-string e)))
    (mycmd "--bogus")
    #f))

(test-equal "a long option that takes no value refuses one"
  "flagcmd: option --flag doesn't allow an argument"
  (guard (e (else (error-message-string e)))
    (let ((flagcmd (lambda args
                     (eshell-eval-using-options
                      "flagcmd" args
                      '((#\f "flag" #f flag-on "a flag")
                        :usage "[OPTION]...")
                      (list flag-on args)))))
      (flagcmd "--flag=1")
      #f)))

(test-equal "option variables and args are bound for the body"
  '("a" "b" "c")
  (let ((xe (lambda args
              (eshell-eval-using-options
               "xe" args
               '((#\n #f (#t) nop "x"))
               (cons "a" args)))))
    (xe "b" "c")))

(test-equal ":preserve-args keeps the arguments as data"
  '(#f ("a" ("b" "c")))
  (let ((xe (lambda args
              (eshell-eval-using-options
               "xe" args
               '((#\n #f (#t) nop "x") :preserve-args)
               (list nop args)))))
    (xe "a" (list "b" "c"))))

(test-equal ":parse-leading-options-only stops at the first positional"
  '(#f ("a" "-n" "b"))
  (let ((xe (lambda args
              (eshell-eval-using-options
               "xe" args
               '((#\n #f (#t) nop "x")
                 :parse-leading-options-only)
               (list nop args)))))
    (xe "a" "-n" "b")))

(test-equal "without :parse-leading-options-only later options are parsed"
  '((#t) ("a" "b"))
  (let ((xe (lambda args
              (eshell-eval-using-options
               "xe" args
               '((#\n #f (#t) nop "x"))
               (list nop args)))))
    (xe "a" "-n" "b")))

(test-equal ":show-usage with no arguments makes usage the error"
  #t
  (let ((xe (lambda args
              (eshell-eval-using-options
               "xe" args
               '((#\n #f (#t) nop "x")
                 :usage "[OPTION]..."
                 :show-usage)
               (list nop args)))))
    (let ((msg (guard (e (else (error-message-string e)))
                 (xe)
                 #f)))
      (string-prefix-p "usage: xe [OPTION]..." msg))))

(test-equal "the usage message is Emacs's"
  (string-append
   "usage: mycmd [OPTION]... OBJECT...\n\n"
   "    -n                   no newline\n"
   "    -N                   newline\n"
   "    -E                   disable\n"
   "    -h, --help           help\n"
   "    -l, --long           takes a value\n")
  (guard (e (else (error-message-string e)))
    (let ((mycmd2 (lambda args
                    (eshell-eval-using-options
                     "mycmd" args
                     '((#\n #f (#f) output-newline "no newline")
                       (#\N #f (#t) output-newline "newline")
                       (#\E #f #f disable "disable")
                       (#\h "help" #f #f "help")
                       (#\l "long" #t long-val "takes a value")
                       :usage "[OPTION]... OBJECT...")
                     nil))))
      (mycmd2 "-h"))))

(test-equal "the external usage tail is Emacs's"
  (string-append
   "usage: xext [OPTION]...\n\n"
   "    -h, --help           help\n\n"
   "This command is implemented in Lisp.  If an unrecognized option is\n"
   "passed to this command, the external version ‘/bin/ls’\n"
   "will be called instead.")
  (parameterize ((*eshell-search-path-function* (lambda (name) "/bin/ls")))
    (guard (e (else (error-message-string e)))
      (let ((xext (lambda args
                    (eshell-eval-using-options
                     "xext" args
                     '((#\h "help" #f #f "help")
                       :usage "[OPTION]..."
                       :external "ls")
                     nil))))
        (xext "-h")))))

(test-equal "an unknown option with :external runs the external command"
  '(#t ("-z"))
  (parameterize ((*eshell-search-path-function* (lambda (name) "/bin/ls"))
                 (*eshell-external-command-function*
                  (lambda (cmd orig-args)
                    (list (equal? cmd "/bin/ls") orig-args))))
    (let ((xext (lambda args
                  (eshell-eval-using-options
                   "xext" args
                   '((#\n #f (#t) nop "x")
                     :usage "[OPTION]..."
                     :external "ls")
                   (list nop args)))))
      (catch 'eshell-external
        (lambda () (xext "-z"))
        (lambda (key val) val)))))

;;------------------------------------------------------------------
;; the support functions
;;------------------------------------------------------------------

(test-equal "eshell--get-option-symbols drops keywords and duplicates"
  '(output-newline disable)
  (eshell--get-option-symbols
   '((#\n #f (#f) output-newline "a")
     (#\N #f (#t) output-newline "b")
     (#\E #f #f disable "c")
     (#\h "help" #f #f "d")
     :usage "[OPTION]")))

(test-equal "eshell--split-switch short with and without a value"
  (list (cons #\a "bc") (cons #\a #f))
  (list (eshell--split-switch "abc" 0)
        (eshell--split-switch "a" 0)))

(test-equal "eshell--split-switch long with and without ="
  (list (cons "foo" "bar") (cons "foo" #f))
  (list (eshell--split-switch "foo=bar" 1)
        (eshell--split-switch "foo" 1)))

(test-equal "eshell--process-args returns values then positional args"
  '((#f) #f "a" "b")
  (parameterize ((*eshell--args* '("a" "b")))
    (eshell--process-args
     "mycmd" '("a" "b" "-n")
     '((#\n #f (#f) output-newline "a")
       (#\N #f (#t) output-newline "b"))
     '(output-newline disable))))

(test-equal "eshell--do-opts returns the parsed args"
  '((#f) "x")
  (eshell--do-opts
   "mycmd" '("-n" "x") '("-n" "x")
   '((#\n #f (#f) output-newline "a"))
   '(output-newline)))

(test-equal "eshell--do-opts signals eshell-external for an unknown option"
  '(RAN "/bin/ls")
  (parameterize ((*eshell-search-path-function* (lambda (name) "/bin/ls"))
                 (*eshell-external-command-function*
                  (lambda (cmd orig-args)
                    (list 'RAN cmd))))
    (catch 'eshell-external
      (lambda ()
        (eshell--do-opts
         "mycmd" '("-z") '("-z")
         '((#\n #f (#f) output-newline "a")
           :external "ls")
         '(output-newline)))
      (lambda (key val) val))))

(test-equal "eshell-show-usage throws eshell-usage"
  "usage: x [OPTION]...\n\n    -n                   no newline\n"
  (catch 'eshell-usage
    (lambda ()
      (eshell-show-usage "x" '((#\n #f #f nop "no newline")
                               :usage "[OPTION]...")))
    (lambda (key val) val)))

(test-equal "eshell--process-option refuses a value for a flag long option"
  "x: option --n doesn't allow an argument"
  (let ((opt-vals (list (cons 'nop #f))))
    (guard (e (else (error-message-string e)))
      (eshell--process-option
       "x" "n=1" 1 0
       '((#\n "n" #f nop "no newline"))
       opt-vals)
      #f)))

(test-end)
