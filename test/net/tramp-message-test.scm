;; Tests for `(schemacs net tramp-message)' - GNU Emacs's
;; `lisp/net/tramp-message.el'.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer) get-buffer get-buffer-create
              with-current-buffer current-buffer)
        (only (schemacs files) kill-buffer)
        (only (schemacs editfns) insert buffer-string point-min point-max goto-char)
        (only (schemacs search) re-search-forward match-string)
        (only (schemacs net tramp-message)
              make-tramp-file-name tramp-file-name-p
              tramp-file-name-method tramp-file-name-user
              tramp-file-name-domain tramp-file-name-host
              tramp-file-name-port tramp-file-name-localname
              tramp-file-name-hop copy-tramp-file-name
              tramp-file-name-user-domain tramp-file-name-host-port
              tramp-debug-buffer-name tramp-get-debug-buffer
              tramp-debug-outline-regexp tramp-debug-outline-level
              *tramp-verbose* *tramp-debug-command-messages*
              tramp-message tramp-error tramp-user-error
              with-tramp-debug-message
              *tramp-debug-nesting*))

(test-begin "schemacs_net_tramp_message")

(define v
  (make-tramp-file-name ':method "ssh" ':user "alice" ':domain "dom"
                        ':host "host" ':port "22" ':localname "/tmp/x"
                        ':hop "h"))

(test-equal "struct predicate and accessors"
  '(#t "ssh" "alice" "dom" "host" "22" "/tmp/x" "h")
  (list (tramp-file-name-p v)
        (tramp-file-name-method v)
        (tramp-file-name-user v)
        (tramp-file-name-domain v)
        (tramp-file-name-host v)
        (tramp-file-name-port v)
        (tramp-file-name-localname v)
        (tramp-file-name-hop v)))

(test-equal "the copier copies"
  '(#t)
  (let ((c (copy-tramp-file-name v)))
    (list (and (tramp-file-name-p c) (not (eq? c v))
               (equal? c v)))))

(test-equal "user-domain and host-port use the prefix formats"
  '("alice%dom" "host#22")
  (list (tramp-file-name-user-domain v)
        (tramp-file-name-host-port v)))

(test-equal "debug buffer names follow the method and host"
  '("*debug tramp/ssh alice%dom@host#22*"
    "*debug tramp/ssh host*")
  (list (tramp-debug-buffer-name v)
        (tramp-debug-buffer-name
         (make-tramp-file-name ':method "ssh" ':host "host"))))

(test-equal "an outline line's level is its verbosity plus one"
  7
  (with-temp-buffer
    (insert "12:34:56.789012 foo (6) # hello\n")
    (goto-char (point-min))
    (re-search-forward tramp-debug-outline-regexp (point-max) #t)
    (tramp-debug-outline-level)))

(test-assert "tramp-message writes level 4 to the debug buffer"
  (let ((b (get-buffer "*debug tramp/ssh alice%dom@host#22*"))
        (ok #f))
    (when b (kill-buffer b))
    (parameterize ((*tramp-verbose* 4)
                   (*tramp-debug-command-messages* #f)
                   (*tramp-debug-nesting* ""))
      (tramp-message v 4 "hello %s" "world")
      (let ((buf (tramp-get-debug-buffer v)))
        (with-current-buffer buf
          (let ((s (buffer-string)))
            (set! ok (and (string-contains s ";; Emacs: 31.1 Tramp: 2.9.0-pre")
                          (string-contains s "(4) # hello world")))))
        (kill-buffer buf)))
    ok))

(test-equal "a level above tramp-verbose creates no debug message"
  #f
  (let ((b (get-buffer "*debug tramp/ssh host*")))
    (when b (kill-buffer b))
    (parameterize ((*tramp-verbose* 3)
                   (*tramp-debug-command-messages* #f))
      (tramp-message (make-tramp-file-name ':method "ssh" ':host "host")
                     5 "quiet %s" "yes")
      (get-buffer "*debug tramp/ssh host*"))))

(test-assert "tramp-error signals"
  (guard (e (else #t))
    (parameterize ((*tramp-verbose* 0))
      (tramp-error nil 1 "boom %s" "now"))
    #f))

(test-assert "tramp-user-error signals"
  (guard (e (else #t))
    (parameterize ((*tramp-verbose* 0))
      (tramp-user-error nil "pilot %s" "error"))
    #f))

(test-assert "with-tramp-debug-message brackets a body that logs"
  (let ((ok #f)
        (vv (make-tramp-file-name ':method "ssh" ':host "bracket"))
        (buf (get-buffer "*debug tramp/ssh bracket*")))
    (when buf (kill-buffer buf))
    (parameterize ((*tramp-verbose* 6)
                   (*tramp-debug-command-messages* #t)
                   (*tramp-debug-nesting* ""))
      (let ((r (with-tramp-debug-message vv "operation"
                 (tramp-message vv 6 "inner")
                 'done)))
        (let ((db (tramp-get-debug-buffer vv)))
          (with-current-buffer db
            (let ((s (buffer-string)))
              (set! ok (and (equal? r 'done)
                            (string-contains s "(4) # operation ...")
                            (string-contains s "(6) # inner")
                            (string-contains s "(5) # operation ... done")))))
          (kill-buffer db))))
    ok))

(test-assert "a silent body's entry message is discarded"
  (let ((vv (make-tramp-file-name ':method "ssh" ':host "bracket2"))
        (buf (get-buffer "*debug tramp/ssh bracket2*")))
    (when buf (kill-buffer buf))
    (parameterize ((*tramp-verbose* 6)
                   (*tramp-debug-command-messages* #t)
                   (*tramp-debug-nesting* ""))
      (with-tramp-debug-message vv "silent" #f)
      (not (get-buffer "*debug tramp/ssh bracket2*")))))

(test-end "schemacs_net_tramp_message")
