;; Tests for `(schemacs vc vc)' and `(schemacs vc vc-git)': GNU Emacs's
;; `vc-registered', `vc-git-registered' and the `vc-backend' cache
;; (`lisp/vc/vc-hooks.el', `lisp/vc/vc-git.el').

(import (scheme base) (scheme file) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs files) make-temp-file make-directory)
        (only (schemacs callproc) call-process)
        (only (schemacs fileio) *file-name-handler-alist*)
        (only (schemacs vc vc)
              vc-registered vc-backend vc-file-getprop vc-file-setprop
              *vc-handled-backends* vc-default-registered)
        (only (schemacs vc vc-git) vc-git-registered))

(define %root (string-append (make-temp-file "schemacs-vc-test" #t) "/"))
(define %repo (string-append %root "repo/"))
(define %tracked (string-append %repo "tracked.txt"))
(define %untracked (string-append %repo "untracked.txt"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(define (write-file-text path text)
  (call-with-output-file path
    (lambda (port) (display text port))))

(make-directory %repo #t)
(write-file-text %tracked "tracked\n")
(write-file-text %untracked "untracked\n")
(sh "-C" %repo "init" "-q")
(sh "-C" %repo "config" "user.email" "test@example.com")
(sh "-C" %repo "config" "user.name" "Test")
(sh "-C" %repo "add" "tracked.txt")
(sh "-C" %repo "commit" "-qm" "init")

(test-begin "schemacs_vc_vc")

(test-begin "schemacs_vc_vc_registered")

(test-equal "vc-git-registered is true for a tracked file"
  #t (if (vc-git-registered %tracked) #t #f))

(test-equal "vc-git-registered is false for an untracked file"
  #f (if (vc-git-registered %untracked) #t #f))

(test-equal "vc-registered sets vc-backend to Git for a tracked file"
  (list #t 'Git 'Git)
  (parameterize ((*vc-handled-backends* '(Git)))
    (let ((r (vc-registered %tracked)))
      (list (if r #t #f)
            (vc-backend %tracked)
            (vc-file-getprop %tracked 'vc-backend)))))

(test-equal "vc-registered marks an unregistered file as none and vc-backend answers nil"
  (list #f #f 'none)
  (parameterize ((*vc-handled-backends* '(Git)))
    (let ((r (vc-registered %untracked)))
      (list (if r #t #f)
            (vc-backend %untracked)
            (vc-file-getprop %untracked 'vc-backend)))))

(test-equal "vc-registered with no handled backends answers nil for a fresh file"
  #f (let ((fresh (string-append %repo "fresh.txt")))
       (parameterize ((*vc-handled-backends* '()))
         (vc-registered fresh))))

(test-equal "vc-default-registered answers nil"
  #f (vc-default-registered 'RCS %tracked))

(test-equal "vc-registered dispatches to the file-name handler"
  (list 'handled
        '((file-name-directory "/mock:vc-file")
          (vc-registered "/mock:vc-file")))
  (let ((calls '()))
    (parameterize ((*file-name-handler-alist*
                    (list (cons "/mock:"
                                (lambda (op file)
                                  (set! calls (append calls (list (list op file))))
                                  (if (eq? op 'file-name-directory)
                                      "/mock:/"
                                      'handled))))))
      (list (vc-registered "/mock:vc-file")
            calls))))

(test-end "schemacs_vc_vc_registered")

(test-end "schemacs_vc_vc")
