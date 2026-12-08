;; Tests for `(schemacs server)' - GNU Emacs's `lisp/server.el' over
;; this tree's network process half: `server-start' makes a local
;; socket, an emacsclient-style connection gets the `-emacs-pid'
;; greeting and an `-eval' request gets a `-print' answer, and
;; `server-stop' takes the socket away.
;;
;; The expectations are Emacs 31.1's protocol answers for the same
;; requests; the evaluation itself is Scheme's (the departure
;; `eval-expression' also carries).
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) getpid string-contains)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs server)
       *server-name* *server-use-tcp* server-process server-start
       server-stop server-running-p server-socket-dir server-clients
       *server-client-instructions* server-quote-arg)
 (only (schemacs fns) concat)
 (only (schemacs process)
       make-network-process process-send-string process-status process-name
       accept-process-output process-list delete-process processp)
 (only (schemacs fileio) file-exists-p expand-file-name))

(define %name (string-append "schemacs-test-" (number->string (getpid))))
(define %path (expand-file-name %name server-socket-dir))
(define %answers '())

(parameterize ((*server-name* %name)
               (*server-use-tcp* #f)
               (*server-client-instructions* #f))
  (test-begin "schemacs_server")

  (server-start #f #t)

  (test-assert "server-start makes a listening process"
    (processp server-process))
  (test-equal "the socket file is there"
    #t (file-exists-p %path))
  (test-equal "a listening server's status is listen"
    'listen (process-status server-process))
  (test-equal "and server-running-p says it is running"
    #t (server-running-p %name))

  ;; An emacsclient-style connection.
  (define client
    (make-network-process ':name "test-client" ':server #f
                          ':family 'local ':service %path ':noquery #t
                          ':filter (lambda (proc text)
                                     (set! %answers (cons text %answers)))))
  (define (pump pred)
    (let loop ((n 0))
      (cond ((pred) #t)
            ((>= n 20000) #f)
            (else (accept-process-output #f 0)
                  (loop (+ n 1))))))

  (test-assert "the connection is open"
    (eq? 'open (process-status client)))
  ;; The greeting comes with the first request, as emacsclient's does.
  (process-send-string client
                       (concat "-eval " (server-quote-arg "(+ 1 2)") " \n"))
  (define (all-answers) (apply string-append (reverse %answers)))
  (test-assert "the server greets the client with its pid"
    (pump (lambda ()
            (string-contains (all-answers)
                             (string-append "-emacs-pid "
                                            (number->string (getpid))
                                            "\n")))))
  (test-assert "an -eval request is answered with -print"
    (pump (lambda () (string-contains (all-answers) "-print 3&n\n"))))
  (test-equal "and the answer is the evaluation's"
    #t (and (string-contains (all-answers) "-print 3&n\n") #t))

  (delete-process client)
  (test-equal "a deleted connection is closed"
    'closed (process-status client))

  (server-stop)
  (test-equal "server-stop removes the socket file"
    #f (file-exists-p %path))
  (test-equal "and the server process is gone"
    #f server-process)
  (test-equal "a stopped server is not running"
    #f (server-running-p %name))

  (test-end "schemacs_server"))
