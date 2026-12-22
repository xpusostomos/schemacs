;; Tests for `(schemacs callproc)' - `call-process-region' and company.
;;
;; This file covers `process-lines' and its two relatives
;; (`subr.el:...', placed here because `subr.scm` is below this library
;; and cannot call `call-process'), a primitive `magit-git.el`'s
;; `magit--early-process-lines' needs. Every expectation is Emacs
;; 31.1's own answer for the same program and arguments, measured with
;; `emacs -Q --batch' first. The tree's nil prints as `()' (an empty
;; line list) or `#f' (a caught error), where Emacs prints nil.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs callproc)
       call-process process-lines process-lines-ignore-status
       process-lines-handling-status)
 (only (schemacs editfns) buffer-string)
 (only (schemacs subr) error-message-string with-temp-buffer)
 (only (schemacs env)
       *process-environment* getenv with-environment-variables)
 (only (schemacs buffer) default-directory current-buffer
       set!buffer-default-directory)
 (only (schemacs fileio) expand-file-name))

(test-begin "schemacs_callproc")

;;----------------------------------------------------------------------
;; process-lines - one line per output line
;;----------------------------------------------------------------------
(test-equal "one line of output"
  '("hi")
  (process-lines "echo" "hi"))
(test-equal "several lines, trailing newline"
  '("x" "y")
  (process-lines "sh" "-c" "printf 'x\\ny\\n'"))
(test-equal "the last line needs no newline"
  '("x" "y")
  (process-lines "sh" "-c" "printf 'x\\ny'"))
(test-equal "no output is no lines"
  '()
  (process-lines "true"))
(test-equal "a non-zero exit is an error with the status"
  "false exited with status 1"
  (guard (e (#t (error-message-string e)))
    (process-lines "false")))

;;----------------------------------------------------------------------
;; The status variants
;;----------------------------------------------------------------------
(test-equal "ignore-status collects output from a failing program"
  '("out")
  (process-lines-ignore-status "sh" "-c" "echo out; exit 3"))
(test-equal "the handler is called with the status before the output"
  (list '("out") 3)
  (let ((seen #f))
    (list (process-lines-handling-status
           "sh" (lambda (status) (set! seen status)) "-c"
           "echo out; exit 3")
          seen)))


;;----------------------------------------------------------------------
;; The child's environment - callproc.c's `make_environment_block'
;;----------------------------------------------------------------------
;;
;; `call-process' builds the child's environment from
;; `process-environment' (the C does it from the same variable); the
;; absolute `/bin/sh' is used so the program test does not depend on the
;; PATH in the parameterized entries.

(test-equal "the child sees process-environment"
  '("fromparam")
  (parameterize ((*process-environment* (list "MAGIT_TEST_CHILD=fromparam")))
    (process-lines "/bin/sh" "-c" "echo $MAGIT_TEST_CHILD")))

(test-equal "a lone name removes the variable from the child"
  '("unset")
  (parameterize ((*process-environment* (list "HOME")))
    (process-lines "/bin/sh" "-c" "echo ${HOME-unset}")))

(test-equal "with no rebinding the inherited environment is used"
  #t
  (string=? (car (process-lines "/bin/sh" "-c" "echo $HOME"))
            (getenv "HOME")))

(test-equal "with-environment-variables reaches the child"
  '("w")
  (with-environment-variables (("MAGIT_TEST_W" "w"))
    (process-lines "/bin/sh" "-c" "echo $MAGIT_TEST_W")))

;; `make_environment_block` passes `PWD` down with the value of the
;; child's directory, trailing slashes stripped (callproc.c:1836).
(test-equal "PWD in the child is the default-directory"
  (let ((dir (default-directory)))
    (let loop ((i (string-length dir)))
      (if (and (> i 2) (char=? (string-ref dir (- i 1)) #\/))
          (loop (- i 1))
          (substring dir 0 i))))
  (car (process-lines "/bin/sh" "-c" "echo $PWD")))

;; Emacs's `get_current_directory` expands an abbreviated
;; `default-directory` (`callproc.c:158`): `locate-dominating-file`
;; answers `~/...`, and the shell's `cd` must not be given a literal `~`.
(test-equal "an abbreviated default-directory is expanded for the child"
  (expand-file-name "~/")
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) "~/")
    (string-append
     (car (process-lines "/bin/sh" "-c" "pwd"))
     "/")))

;; The C hands duplicate entries to `execve` as they are, so a child's
;; libc `getenv` answers the first; GNU `env` would keep the last, so
;; the port keeps the first.
(test-equal "a duplicated entry keeps its first value"
  '("first")
  (parameterize ((*process-environment*
                  (list "MAGIT_TEST_DUP=first" "MAGIT_TEST_DUP=second")))
    (process-lines "/bin/sh" "-c" "echo $MAGIT_TEST_DUP")))

(test-equal "call-process accepts a one-element (REAL-BUFFER) pair"
  "hi\n"
  (with-temp-buffer
    (call-process "/bin/sh" #f (list #t) #f
                  "-c" "echo hi; echo err >&2")
    (buffer-string)))

(test-end "schemacs_callproc")
