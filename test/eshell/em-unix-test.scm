;; Tests for `(schemacs eshell em-unix)': GNU Emacs's
;; `lisp/eshell/em-unix.el'.  Expectations marked Emacs were measured
;; on installed GNU Emacs 31.1 (`emacs -Q --batch`).

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) open-output-file close-port)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs files) make-temp-file file-exists-p)
        (only (schemacs fileio) file-directory-p file-symlink-p file-user-uid
              directory-file-name file-name-nondirectory)
        (only (schemacs buffer) set!buffer-default-directory current-buffer)
        (only (schemacs fns) make-hash-table)
        (only (schemacs eshell eshell) eshell-command-result)
        (only (schemacs eshell esh-module) *eshell-modules-list*)
        (only (schemacs eshell em-unix)
              eshell-unix-load-hook *eshell-plain-grep-behavior*
              *eshell-plain-diff-behavior* *eshell-plain-locate-behavior*
              *eshell-rm-removes-directories*
              *eshell-rm-interactive-query* *eshell-mv-interactive-query*
              *eshell-mv-overwrite-files* *eshell-cp-interactive-query*
              *eshell-cp-overwrite-files* *eshell-ln-interactive-query*
              *eshell-ln-overwrite-files* *eshell-default-target-is-dot*
              *eshell-du-prefer-over-ange* eshell-interactive-query-p
              eshell-nil-blank-string eshell/rm eshell/mkdir eshell/rmdir
              eshell/mv eshell/cp eshell/ln eshell/cat
              eshell-du-sum-directory eshell/du eshell/occur
              eshell/whoami *man-function* *info-find-node-function*
              *info-directory-function* *info-menu-function*
              *locate-with-filter-function* *grep-mode-function*))

(test-begin "schemacs_eshell_em_unix")

(define dir (string-append (make-temp-file "schemacs-em-unix-" 'dir) "/"))

(define (touch name content)
  (let ((p (open-output-file (string-append dir name))))
    (display content p)
    (close-port p)))

(define (path name) (string-append dir name))

(touch "a.txt" "hello\n")
(touch "d1.txt" "abc")
(touch "d2.txt" "wxyz")

(define (with-unix-env thunk)
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) dir)
    (parameterize ((*eshell-modules-list*
                    '(eshell-basic eshell-dirs eshell-hist eshell-ls
                      eshell-pred eshell-unix)))
      (thunk))))

;;------------------------------------------------------------------
;; Options and small helpers.
;;------------------------------------------------------------------

(test-equal "option defaults"
  (list '() #f #f #f 'root 'root #t 'root #t 'root #f #f #f)
  (list (eshell-unix-load-hook)
        (*eshell-plain-grep-behavior*)
        (*eshell-plain-diff-behavior*)
        (*eshell-plain-locate-behavior*)
        (*eshell-rm-interactive-query*)
        (*eshell-mv-interactive-query*)
        (*eshell-mv-overwrite-files*)
        (*eshell-cp-interactive-query*)
        (*eshell-cp-overwrite-files*)
        (*eshell-ln-interactive-query*)
        (*eshell-ln-overwrite-files*)
        (*eshell-default-target-is-dot*)
        (*eshell-du-prefer-over-ange*)))

(test-equal "more option defaults"
  '(#f #f)
  (list (*eshell-rm-removes-directories*) (*eshell-default-target-is-dot*)))

(test-equal "interactive-query-p"
  (list #f #t (= (file-user-uid) 0))
  (list (eshell-interactive-query-p #f)
        (eshell-interactive-query-p #t)
        (eshell-interactive-query-p 'root)))

(test-equal "nil-blank-string"
  (list #f " a ")
  (list (eshell-nil-blank-string "  \t")
        (eshell-nil-blank-string " a ")))

;;------------------------------------------------------------------
;; The command aliases through Eshell itself.
;;------------------------------------------------------------------

(test-equal "cat prints a file"
  "hello\n"
  (with-unix-env (lambda () (eshell-command-result "cat a.txt"))))

(test-equal "mkdir mv cp ln rm rmdir and time"
  (list #f #f #f #f #f #f #f "hi")
  (with-unix-env
   (lambda ()
     (list (eshell-command-result "mkdir sub")
           (eshell-command-result "mv a.txt b.txt")
           (eshell-command-result "cp b.txt c.txt")
           (eshell-command-result "ln -s b.txt ln")
           (eshell-command-result "rm c.txt")
           (eshell-command-result "rmdir sub")
           (eshell-command-result "rm b.txt")
           (eshell-command-result "time echo hi")))))

(test-equal "the filesystem is as the commands left it"
  (list #f #f #f)
  (list (file-exists-p (path "a.txt"))
        (file-exists-p (path "b.txt"))
        (file-directory-p (path "sub"))))

(test-equal "basename and dirname"
  (list "c.txt" "/a/b/")
  (with-unix-env
   (lambda ()
     (list (eshell-command-result "basename /a/b/c.txt")
           (eshell-command-result "dirname /a/b/c.txt")))))

(test-equal "whoami is the login name"
  "chris"
  (with-unix-env (lambda () (eshell-command-result "whoami"))))

(test-equal "occur with too many arguments"
  "usage: occur: (REGEXP &optional NLINES)"
  (guard (e (else (error-object-message e)))
    (eshell/occur "a" "b" "c")))

;;------------------------------------------------------------------
;; du's directory walk (the in-Lisp core).
;;------------------------------------------------------------------

(test-equal "eshell-du-sum-directory sums sizes and prints"
  (list 7.0 '((3 "d1.txt") (4 "d2.txt"))
        (list 7.0 (file-name-nondirectory (directory-file-name dir))))
  (let ((seen (make-hash-table ':test 'equal))
        (printed '()))
    (let ((r (eshell-du-sum-directory
              (directory-file-name dir) #f
              ':print-function (lambda (s n)
                                 (set! printed (append printed (list (list s (file-name-nondirectory n))))))
              ':show-all #t
              ':seen-files seen)))
      (list r (list-head printed 2) (list-ref printed 2)))))

;;------------------------------------------------------------------
;; Unported-package seams signal.
;;------------------------------------------------------------------

(test-assert "man seam signals"
  (guard (e (else (string? (error-object-message e))))
    ((*man-function*) "ls") #f))

(test-assert "info seam signals"
  (guard (e (else (string? (error-object-message e))))
    ((*info-find-node-function*) "f" "Top") #f))

(test-end)
