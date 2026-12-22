;; Tests for `(schemacs eshell em-tramp)': GNU Emacs's
;; `lisp/eshell/em-tramp.el'.  Expectations marked Emacs were measured on
;; installed GNU Emacs 31.1 (`emacs -Q --batch`).

(import (scheme base) (scheme write)
        (only (guile) catch)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer) current-buffer default-directory
              set!buffer-default-directory hook-value)
        (only (schemacs pcomplete) *pcomplete-try-first-hook*)
        (only (schemacs eshell esh-module) *eshell-modules-list*)
        (only (schemacs eshell esh-cmd) eshell-complex-commands)
        (only (schemacs eshell esh-util) eshell-alias-function-info)
        (only (schemacs eshell em-unix) eshell-complete-host-reference)
        (only (schemacs eshell em-tramp)
              eshell-tramp-initialize eshell/su eshell/sudo eshell/doas
              eshell--method-wrap-directory)
        (only (schemacs net tramp) *tramp-default-host*))

(test-begin "schemacs_eshell_em_tramp")

(test-equal "initialize registers the three complex commands and completion hook"
  (list #t '("su" "sudo" "doas" "ls"))
  (parameterize ((*eshell-modules-list* '(eshell-cmpl)))
    (with-temp-buffer
      (eshell-tramp-initialize)
      (list (if (memq eshell-complete-host-reference
                      (hook-value *pcomplete-try-first-hook*))
                #t #f)
            (eshell-complex-commands)))))

(test-equal "the three commands are registered in the alias registry"
  (list (cons eshell/su 'eshell-tramp)
        (cons eshell/sudo 'eshell-tramp)
        (cons eshell/doas 'eshell-tramp))
  (list (eshell-alias-function-info "su")
        (eshell-alias-function-info "sudo")
        (eshell-alias-function-info "doas")))

(test-equal "eshell--method-wrap-directory wraps a local directory (Emacs)"
  (string-append "/sudo:root@" (*tramp-default-host*) ":/tmp/foo")
  (eshell--method-wrap-directory "/tmp/foo" "sudo"))

(test-equal "eshell--method-wrap-directory honors an explicit user (Emacs)"
  (string-append "/sudo:alice@" (*tramp-default-host*) ":/tmp/foo")
  (eshell--method-wrap-directory "/tmp/foo" "sudo" "alice"))

(define (catch-replace-in path thunk)
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) path)
    (catch 'eshell-replace-command
      thunk
      (lambda (key val) val))))

(test-equal "eshell/su parses a cd to the su Tramp prefix (Emacs shape)"
  (let ((host (*tramp-default-host*)))
    (list
     (catch-replace-in "/tmp/" (lambda () (eshell/su)))
     (catch-replace-in "/tmp/" (lambda () (eshell/su "-l" "alice")))))
  (let ((host (*tramp-default-host*)))
    (list
     `(eshell-with-copied-handles
       (eshell-do-command
        (eshell-named-command "cd"
                              (list ,(string-append "/su:root@" host ":/tmp/")))))
     `(eshell-with-copied-handles
       (eshell-do-command
        (eshell-named-command "cd"
                              (list ,(string-append "/su:alice@" host ":~/"))))))))

(test-equal "eshell/sudo builds the Tramp directory binding form (Emacs)"
  (let ((host (*tramp-default-host*)))
    `(let ((default-directory ,(string-append "/sudo:alice@" host ":/tmp/")))
       (eshell-named-command '"ls" '("-l"))))
  (catch-replace-in "/tmp/"
                    (lambda () (eshell/sudo "-u" "alice" "ls" "-l"))))

(test-equal "eshell/doas builds the Tramp directory binding form"
  (let ((host (*tramp-default-host*)))
    `(let ((default-directory ,(string-append "/doas:root@" host ":/tmp/")))
       (eshell-named-command '"whoami" '())))
  (catch-replace-in "/tmp/"
                    (lambda () (eshell/doas "whoami"))))

(test-end "schemacs_eshell_em_tramp")
