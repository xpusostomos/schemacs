;; Tests for `(schemacs net tramp-compat)' - GNU Emacs's `lisp/net/tramp-compat.el'.

(import (scheme base) (scheme write) (scheme file)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs version) emacs-version)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer) allocate-buffer set-buffer current-buffer
              buffer-local-value local-variable-p set!buffer-default-directory)
        (only (schemacs fileio) file-exists-p *file-name-handler-alist*)
        (only (schemacs files) default-directory delete-file)
        (only (schemacs international mule-conf) *password-colon-equivalents*)
        (only (schemacs symbol-props) put)
        (only (schemacs net tramp-compat)
              tramp-compat-emacs-compiled-version tramp-compat-funcall
              tramp-compat-temporary-file-directory
              tramp-compat-make-temp-name tramp-compat-make-temp-file
              tramp-compat-error-type-p tramp-compat-auth-info-password
              tramp-compat-password-colon-equivalents
              tramp-compat-connection-local-p
              tramp-compat-connection-local-value
              tramp-temp-name-prefix)
        (only (schemacs files-x)
              connection-local-set-profile-variables
              connection-local-set-profiles
              connection-local-value
              connection-local-p
              with-connection-local-variables
              with-connection-local-application-variables)
        (only (guile) string-contains))

(test-begin "schemacs_net_tramp_compat")

(test-equal "compiled version is the running Emacs version"
  emacs-version
  tramp-compat-emacs-compiled-version)

(test-assert "compat-funcall calls a procedure"
  (eqv? 3 (tramp-compat-funcall (lambda (x) (+ x 1)) 2)))

(test-assert "compat-funcall answers nil for a non-function"
  (not (tramp-compat-funcall 'no-such-function 1)))

(test-assert "the temporary directory exists and ends in a slash"
  (let ((d tramp-compat-temporary-file-directory))
    (and (string? d)
         (string=? "/" (substring d (- (string-length d) 1)))
         (file-exists-p d))))

(test-assert "temp names use the tramp prefix in the temporary directory"
  (let ((n (tramp-compat-make-temp-name)))
    (and (string? n)
         (string-contains n tramp-temp-name-prefix)
         (string-contains n tramp-compat-temporary-file-directory))))

(test-equal "make-temp-file creates the file with the extension"
  #t
  (let ((f (tramp-compat-make-temp-file "example.txt")))
    (let ((present (file-exists-p f))
          (suffix (substring f (- (string-length f) 4))))
      (if present (delete-file f))
      (and present (string=? ".txt" suffix)))))

(test-equal "error-type-p reads the error-conditions property"
  '(my-error error)
  (begin
    (put 'my-error 'error-conditions '(my-error error))
    (tramp-compat-error-type-p 'my-error)))

(test-assert "auth-info-password unwraps the secret"
  (string=? "pw" (tramp-compat-auth-info-password
                  (list ':secret (lambda () "pw")))))

(test-assert "password colon equivalents is the mule-conf parameter"
  (eq? tramp-compat-password-colon-equivalents *password-colon-equivalents*))

;; Connection-local variables through a mock remote handler.
(define (mock-file-remote-p op file . rest)
  (let ((identification (and (pair? rest) (car rest)))
        (connected (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
    (case identification
      ((method) "mock")
      ((user) "user")
      ((host) "host")
      ((localname) "/path/")
      (else "/mock:"))))

(define mock-handler
  (lambda (op . args)
    (if (eq? op 'file-remote-p)
        (apply mock-file-remote-p op args)
        (error "mock handler unexpectedly called: ~a" op))))

(define mock-alist
  (list (cons "\\`/mock:" mock-handler)))

(define test-conn-var "default")

(test-equal "connection-local values apply only under a remote default-directory"
  '("default" #f "set" #t)
  (let ((b (allocate-buffer)))
    (set-buffer b)
    (connection-local-set-profile-variables
     'tramp-test-profile
     '((test-conn-var . "set")))
    (connection-local-set-profiles
     '(:application tramp :machine "host") 'tramp-test-profile)
    (let ((local-before (connection-local-value test-conn-var))
          (p-before (connection-local-p test-conn-var)))
      (parameterize ((*file-name-handler-alist* mock-alist))
        (set!buffer-default-directory (current-buffer) "/mock:/path/")
        (let ((v (connection-local-value test-conn-var))
              (p (connection-local-p test-conn-var)))
          (list local-before p-before v p))))))

(test-equal "with-connection-local-variables binds and unwinds in a remote buffer"
  '("set" #t #f #f)
  (let ((b (allocate-buffer)))
    (set-buffer b)
    (connection-local-set-profile-variables
     'tramp-test-profile-2
     '((test-conn-var . "set")))
    (connection-local-set-profiles
     '(:application tramp :machine "host2") 'tramp-test-profile-2)
    (parameterize ((*file-name-handler-alist*
                    (list (cons "\\`/mock:" mock-handler))))
      (set!buffer-default-directory (current-buffer) "/mock:/path/")
      (let ((inside (with-connection-local-variables
                      (list (buffer-local-value (current-buffer)
                                                'test-conn-var #f)
                            (local-variable-p 'test-conn-var)))))
        (list (car inside) (cadr inside)
              (local-variable-p 'test-conn-var)
              (buffer-local-value (current-buffer) 'test-conn-var #f))))))

(test-equal "application-scoped connection-local variables"
  "app-set"
  (let ((b (allocate-buffer)))
    (set-buffer b)
    (connection-local-set-profile-variables
     'tramp-test-profile-app
     '((test-conn-var . "app-set")))
    (connection-local-set-profiles
     '(:application some-app :machine "host") 'tramp-test-profile-app)
    (parameterize ((*file-name-handler-alist*
                    (list (cons "\\`/mock:" mock-handler))))
      (set!buffer-default-directory (current-buffer) "/mock:/path/")
      (with-connection-local-application-variables 'some-app
        (connection-local-value test-conn-var)))))

(test-end "schemacs_net_tramp_compat")
