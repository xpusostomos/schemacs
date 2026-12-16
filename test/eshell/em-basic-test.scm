;; Tests for `(schemacs eshell em-basic)': GNU Emacs's
;; `lisp/eshell/em-basic.el'.  Expectations marked Emacs were measured on
;; installed GNU Emacs 31.1 (`emacs -Q --batch`).

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs eshell eshell) eshell-command-result)
        (only (schemacs eshell em-basic)
              *eshell-plain-echo-behavior* eshell-echo eshell/echo
              eshell/printnl eshell/listify eshell/umask
              eshell/eshell-debug pcomplete/eshell-mode/eshell-debug)
        (only (schemacs eshell esh-util)
              *eshell-handle-errors* *eshell-debug-command*)
        (only (schemacs files) default-file-modes)
        (only (schemacs fileio) set-default-file-modes)
        (only (schemacs editfns) propertize)
        (only (schemacs textprop) get-text-property))

(test-begin "schemacs_eshell_em_basic")

(test-equal "option default"
  #f
  (*eshell-plain-echo-behavior*))

(test-equal "eshell-echo lisp behavior"
  '("a" "b")
  (eshell/echo "a" "b"))

(test-equal "eshell-echo -N terminates with a newline"
  "a\n"
  (eshell/echo "-N" "a"))

(test-equal "eshell-echo -n compat newline in lisp mode"
  "a\n"
  (eshell/echo "-n" "a"))

(test-equal "eshell-echo plain behavior joins with spaces and newline"
  "a b\n"
  (parameterize ((*eshell-plain-echo-behavior* #t))
    (eshell/echo "a" "b")))

(test-equal "eshell-echo plain behavior -N keeps newline"
  "a b\n"
  (parameterize ((*eshell-plain-echo-behavior* #t))
    (eshell/echo "-N" "a" "b")))

(test-equal "eshell-echo plain behavior -n suppresses newline"
  "a"
  (parameterize ((*eshell-plain-echo-behavior* #t))
    (eshell/echo "-n" "a")))

(test-equal "eshell-echo strips text properties from string arguments"
  (list '("b" "x") #f)
  (let* ((s (propertize "b" 'face 'bold))
         (r (eshell-echo (list s "x") #f)))
    (list r (get-text-property 0 'face (car r)))))

(test-equal "eshell/listify returns one list"
  (list '("a") '("a" "b") '("a" "b"))
  (list (eshell/listify "a")
        (eshell/listify "a" "b")
        (eshell/listify '("a" "b"))))

(test-equal "basic commands through eshell-command-result"
  (list '("hello" "world")
        "hello world\n"
        '("a")
        '("a" "b")
        "a\nb\n")
  (list (eshell-command-result "echo hello world")
        (parameterize ((*eshell-plain-echo-behavior* #t))
          (eshell-command-result "echo hello world"))
        (eshell-command-result "listify a")
        (eshell-command-result "listify a b")
        (eshell-command-result "printnl a b")))

(test-equal "umask reports and changes the default modes"
  '("077\n" "u=rwx,g=,o=\n")
  (let ((old (default-file-modes)))
    (dynamic-wind
      (lambda () #f)
      (lambda ()
        (set-default-file-modes #o700)
        (list (eshell-command-result "umask")
              (eshell-command-result "umask -S")))
      (lambda () (set-default-file-modes old)))))

(test-equal "eshell-debug toggles the debug and error switches"
  (list '(form) #t #f)
  (parameterize ((*eshell-debug-command* '())
                 (*eshell-handle-errors* #t))
    (let ((r (eshell/eshell-debug "form")))
      (list (*eshell-debug-command*)
            (*eshell-handle-errors*)
            r))))

(test-assert "eshell-debug error kind flips eshell-handle-errors"
  (parameterize ((*eshell-handle-errors* #t))
    (eshell/eshell-debug "error")
    (not (*eshell-handle-errors*))))

(test-assert "debug completion function is defined"
  (procedure? pcomplete/eshell-mode/eshell-debug))

(test-end)
