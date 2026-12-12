;; Tests for the network half of `(schemacs process)' - GNU Emacs's
;; `make-network-process' (`process.c:3542'), the part `server.el'
;; stands on: a local (AF_UNIX) listening server, an accepted
;; connection, a client connection, the filters and sentinels, and
;; `process-contact'/`format-network-address'.
;;
;; The expectations are Emacs 31.1's answers for the same arrangement
;; (`(process-status server)' is `listen', an accepted connection is
;; `open', a deleted connection is `closed', the sentinel's reason is
;; "deleted\n"); the shapes are this tree's.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) string-prefix? string-contains)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs process)
       make-network-process process-status process-contact
       process-name process-list process-send-string process-live-p
       process-get process-put delete-process accept-process-output
       format-network-address process-service! process-service-ready-now!)
 (only (schemacs files) make-temp-file)
 (only (schemacs fileio) file-exists-p expand-file-name))

(define %dir (make-temp-file "schemacs-net-test" #t))
(define %path (expand-file-name "srv.sock" %dir))

(define %received '())
(define %conn-events '())
(define %client-events '())

(define (srv-filter proc text)
  (set! %received (cons text %received)))

(define (srv-sentinel proc msg)
  (set! %conn-events (cons (cons (process-name proc) msg) %conn-events)))

(define (cli-sentinel proc msg)
  (set! %client-events (cons msg %client-events)))

(define (pump pred)
  ;; Wait in small sips until PRED holds, with a bounded number of
  ;; sips so a hang is a failure rather than a hang.
  (let loop ((n 0))
    (cond ((pred) #t)
          ((>= n 20000) #f)
          (else
           ;; A zero timeout is `accept-process-output''s "gobble what
           ;; is ready and return" (the C's negative nsecs), so the sip
           ;; does not block.
           (accept-process-output #f 0)
           (process-service!)
           (loop (+ n 1))))))

(define (accepted-process)
  (let loop ((ps (process-list)))
    (cond ((null? ps) #f)
          ((and (string-prefix? "srv <" (process-name (car ps))))
           (car ps))
          (else (loop (cdr ps))))))

(test-begin "schemacs_process_network")

(define server
  (make-network-process
   ':name "srv"
   ':server #t
   ':family 'local
   ':service %path
   ':noquery #t
   ':filter srv-filter
   ':sentinel srv-sentinel))

(test-equal "a listening server's status is listen"
  'listen (process-status server))
(test-equal "the socket file exists"
  #t (file-exists-p %path))
(test-equal "process-contact :server is t for the server"
  #t (process-contact server ':server))
(test-equal "and :local is the socket's path"
  %path (process-contact server ':local))
(test-equal "the process is live while it listens"
  #t (process-live-p server))

(define client
  (make-network-process
   ':name "cli"
   ':server #f
   ':family 'local
   ':service %path
   ':noquery #t
   ':filter (lambda (proc text) #f)
   ':sentinel cli-sentinel))

(test-equal "a connected client's status is open"
  'open (process-status client))
(test-equal "process-contact :server is nil for a connection"
  #f (process-contact client ':server))

;; The server accepts when its descriptor is readable.
(test-assert "the server accepts the connection"
  (pump (lambda () (not (not (accepted-process))))))
(test-equal "the accepted connection's status is open"
  'open (process-status (accepted-process)))
(test-equal "an accepted connection inherits the server's bufferless filter"
  #f (process-contact (accepted-process) ':buffer))

;; **The Gtk front end has no `select`**: its poll timer calls
;; `process-service-ready-now!`, which finds ready descriptors with a
;; zero-timeout select and reads/accepts them. A pending connection and
;; pending output are both serviced by that call alone - no
;; `accept-process-output`.
(define client2
  (make-network-process
   ':name "cli2" ':server #f ':family 'local ':service %path ':noquery #t
   ':filter (lambda (proc text) #f) ':sentinel (lambda (p m) #f)))
(define (connections)
  (length (let loop ((ps (process-list)) (acc '()))
            (cond ((null? ps) acc)
                  ((string-prefix? "srv <" (process-name (car ps)))
                   (loop (cdr ps) (cons (car ps) acc)))
                  (else (loop (cdr ps) acc))))))
(define (service-now-until pred)
  (let loop ((n 0))
    (cond ((pred) #t)
          ((>= n 20000) #f)
          (else (process-service-ready-now!) (loop (+ n 1))))))
(test-assert "process-service-ready-now! accepts a pending connection"
  (service-now-until (lambda () (> (connections) 1))))
(process-send-string client2 "serviced\n")
(test-assert "and reads its output"
  (service-now-until
   (lambda ()
     (let loop ((r %received))
       (cond ((null? r) #f)
             ((string-contains (car r) "serviced") #t)
             (else (loop (cdr r))))))))
(delete-process client2)

;; Data from the client reaches the server's filter.
(process-send-string client "hello\n")
(test-assert "the server's filter receives what the client sends"
  (pump (lambda () (member "hello\n" %received))))
(test-equal "and it is exactly the bytes sent"
  #t (and (member "hello\n" %received) #t))

;; Closing the client gives the accepted connection its sentinel.
(delete-process client)
(test-equal "a deleted connection's status is closed"
  'closed (process-status client))
(test-assert "the connection's sentinel saw it close"
  (pump (lambda () (pair? %conn-events))))

;; process-put/process-get still work on a network process.
(process-put server ':auth-key "key")
(test-equal "process-put stores on the network process"
  "key" (process-get server ':auth-key))

;; A TCP-style address vector formats as a dotted quad and port.
(test-equal "format-network-address on an ipv4 address"
  "127.0.0.1:8080"
  (format-network-address (vector 2130706433 8080)))
(test-equal "OMIT-PORT leaves just the address"
  "127.0.0.1"
  (format-network-address (vector 2130706433 8080) #t))
(test-equal "a local address is its own string"
  %path (format-network-address %path))

;; Deleting the server closes it; its own sentinel runs with :server set.
(delete-process server)
(test-equal "a deleted server's status is closed"
  'closed (process-status server))
(test-equal "process-contact :server survives the deletion"
  #t (process-contact server ':server))

(test-end "schemacs_process_network")
