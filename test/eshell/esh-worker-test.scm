;; Tests for `(schemacs eshell esh-worker)': GNU Emacs 32's
;; `lisp/eshell/esh-worker.el'.  Installed Emacs 31.1 does not have
;; esh-worker; the expectations are taken from the source's contract.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs core gv) setf)
        (only (schemacs subr) with-temp-buffer string-prefix-p)
        (only (schemacs core subr-x) string-join)
        (only (schemacs fns) concat)
        (only (schemacs buffer)
              with-current-buffer current-buffer set!major-mode)
        (only (schemacs editfns) buffer-string insert)
        (only (schemacs eshell esh-util)
              eshell-pipe-broken? eshell-pipe-broken-target
              eshell-stringify eshell-task-p eshell-task-status
              eshell-task-active-p)
        (only (schemacs eshell esh-io)
              eshell-create-handles *eshell-current-handles*
              *eshell-exit-success-p-function*
              *eshell-set-exit-info-function*
              *eshell-ensure-newline-p*
              eshell-output-object-to-target eshell-close-target
              eshell-get-target %eshell-symbol-target-value
              eshell-close-handles)
        (only (schemacs eshell esh-worker)
              eshell-worker-initialize
              eshell-complex-commands set!eshell-complex-commands
              *eshell-complex-commands*
              eshell-worker-create eshell-worker-p
              eshell-worker-status eshell-worker-eshell-buffer
              eshell-worker-output-handles eshell-worker-ensure-newline-p
              eshell-get-pipe eshell-worker-name
              eshell-accumulate-worker-p
              eshell-accumulate-worker-create
              eshell-accumulate-worker-function
              eshell-accumulate-worker-buffer-or-value
              eshell--apply-print eshell/accumulate
              eshell-map-lines-worker-p
              eshell-map-lines-worker-create
              eshell-map-lines-worker-function
              eshell-map-lines-worker-current-line
              eshell-map-lines-worker--apply eshell/map-lines
              eshell-apply-lines-worker-p
              eshell-apply-lines-worker-create
              eshell-apply-lines-worker-args eshell/apply-lines))

(test-begin "schemacs_eshell_esh_worker")

;;------------------------------------------------------------------
;; initialize and eshell-complex-commands
;;------------------------------------------------------------------

(test-equal "worker initialize appends the worker commands buffer-locally"
  (list '("accumulate" "apply-lines" "map-lines" "ls")
        '("ls"))
  (let ((result #f))
    (with-temp-buffer
      (eshell-worker-initialize)
      (set! result (eshell-complex-commands)))
    (list result (eshell-complex-commands))))

;;------------------------------------------------------------------
;; structs: creation, defaults, predicates, accessors
;;------------------------------------------------------------------

(let ((sym (string->symbol "esh-worker-probe-1")))
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (parameterize
        ((*eshell-current-handles*
          (eshell-create-handles sym 'overwrite))
         (*eshell-exit-success-p-function* (lambda () #t)))
      (let* ((h (*eshell-current-handles*))
             (w (eshell-worker-create)))
        (test-equal "base worker defaults"
          (list #t 'run (current-buffer) #t 3 #t)
          (list (eshell-worker-p w)
                (eshell-worker-status w)
                (eshell-worker-eshell-buffer w)
                (eshell-worker-ensure-newline-p w)
                (vector-length (eshell-worker-output-handles w))
                (not (eq? h (eshell-worker-output-handles w)))))
        (let ((w2 (eshell-worker-create ':status 'exit
                                         ':ensure-newline-p #f)))
          (test-equal "base worker initargs override defaults"
            (list 'exit #f #t)
            (list (eshell-worker-status w2)
                  (eshell-worker-ensure-newline-p w2)
                  (eshell-worker-p w2))))
        (test-equal "base worker task protocol and get-pipe"
          (list #t 'run #t w w)
          (list (eshell-task-p w)
                (eshell-task-status w)
                (eshell-task-active-p w)
                (eshell-get-pipe w)
                (eshell-get-target w 'insert)))
        (test-equal "get-pipe on buffer and non-specialized object"
          (list (current-buffer) #f)
          (list (eshell-get-pipe (current-buffer))
                (eshell-get-pipe 42)))
        (let ((aw (eshell-accumulate-worker-create ':function 'identity))
              (mw (eshell-map-lines-worker-create ':function 'identity))
              (lw (eshell-apply-lines-worker-create ':function 'identity)))
          (test-equal "included struct predicates"
            (list #t #t #t #t #t #t #t #f #f #f #f)
            (list (eshell-worker-p aw) (eshell-worker-p mw)
                  (eshell-worker-p lw) (eshell-accumulate-worker-p aw)
                  (eshell-map-lines-worker-p mw)
                  (eshell-map-lines-worker-p lw)
                  (eshell-apply-lines-worker-p lw)
                  (eshell-worker-p 42)
                  (eshell-accumulate-worker-p mw)
                  (eshell-map-lines-worker-p aw)
                  (eshell-apply-lines-worker-p mw)))
          (test-equal "default slot values"
            (list 'identity '() #f #f)
            (list (eshell-accumulate-worker-function aw)
                  (eshell-apply-lines-worker-args lw)
                  (eshell-map-lines-worker-current-line mw)
                  (eshell-accumulate-worker-buffer-or-value aw)))
          (test-equal "worker names"
            (list #t #t)
            (list (string-prefix-p "map-lines "
                                   (eshell-worker-name mw))
                  (string-prefix-p "apply-lines "
                                   (eshell-worker-name lw)))))))))

;;------------------------------------------------------------------
;; get-pipe on a function and on process-like builtins
;;------------------------------------------------------------------

(let ((sym (string->symbol "esh-worker-probe-2")))
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (parameterize
        ((*eshell-current-handles*
          (eshell-create-handles sym 'overwrite))
         (*eshell-exit-success-p-function* (lambda () #t)))
      (let ((w (eshell-get-pipe (lambda (x) x))))
        (test-equal "get-pipe on a function makes an accumulate worker"
          (list #t #t)
          (list (eshell-accumulate-worker-p w)
                (eshell-worker-p w)))
        (eshell-close-target w "finished\n")))))

;;------------------------------------------------------------------
;; eshell-output-object-to-target around: pipe-broken on a dead worker
;;------------------------------------------------------------------

(let ((sym (string->symbol "esh-worker-probe-3")))
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (parameterize
        ((*eshell-current-handles*
          (eshell-create-handles sym 'overwrite)))
      (let ((w (eshell-worker-create)))
        (setf (eshell-worker-status w) 'exit)
        (test-equal "dead worker signals eshell-pipe-broken"
          (list #t w)
          (guard (e ((eshell-pipe-broken? e)
                     (list #t (eshell-pipe-broken-target e))))
            (eshell-output-object-to-target "x" w)))))))

;;------------------------------------------------------------------
;; accumulate worker
;;------------------------------------------------------------------

(let ((sym (string->symbol "esh-worker-probe-acc")))
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (parameterize
        ((*eshell-current-handles*
          (eshell-create-handles sym 'overwrite))
         (*eshell-exit-success-p-function* (lambda () #t))
         (*eshell-set-exit-info-function* (lambda (status . rest) #f)))
      (let* ((w (eshell/accumulate
                 (lambda (s) (concat "R:" (eshell-stringify s)))))
             (r1 (eshell-output-object-to-target "hello" w))
             (r2 (eshell-output-object-to-target " world" w)))
        (test-equal "accumulate output appends into its buffer"
          (list #t #t "hello world")
          (let ((buf (eshell-accumulate-worker-buffer-or-value w)))
            (list r1 r2
                  (with-current-buffer buf (buffer-string)))))))))

(test-equal "accumulate close result and status"
  (list "R:hello world" 'exit #f #f)
  (let ((sym (string->symbol "esh-worker-probe-acc2")))
    (with-temp-buffer
      (set!major-mode 'eshell-mode)
      (parameterize
          ((*eshell-current-handles*
            (eshell-create-handles sym 'overwrite))
           (*eshell-exit-success-p-function* (lambda () #t))
           (*eshell-set-exit-info-function* (lambda (status . rest) #f)))
        (let ((w (eshell/accumulate
                  (lambda (s) (concat "R:" (eshell-stringify s))))))
          (eshell-output-object-to-target "hello" w)
          (eshell-output-object-to-target " world" w)
          (let ((val (let ((res (eshell-close-target w "finished\n")))
                       res)))
            (list (%eshell-symbol-target-value sym)
                  (eshell-worker-status w)
                  (eshell-task-active-p w)
                  (eshell-close-target w "finished\n"))))))))

(test-equal "accumulate single non-string value passes unaltered"
  (list '(a b) #t)
  (let ((sym (string->symbol "esh-worker-probe-acc3")))
    (with-temp-buffer
      (set!major-mode 'eshell-mode)
      (parameterize
          ((*eshell-current-handles*
            (eshell-create-handles sym 'overwrite))
           (*eshell-exit-success-p-function* (lambda () #t))
           (*eshell-set-exit-info-function* (lambda (status . rest) #f)))
        (let* ((got #f)
               (w (eshell/accumulate
                   (lambda (x) (set! got x) (list 'got x)))))
          (eshell-output-object-to-target '(a b) w)
          (eshell-close-target w "finished\n")
          (list got
                (equal? got '(a b))))))))

;;------------------------------------------------------------------
;; map-lines worker
;;------------------------------------------------------------------

(let ((sym (string->symbol "esh-worker-probe-map")))
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (parameterize
        ((*eshell-current-handles*
          (eshell-create-handles sym 'overwrite))
         (*eshell-exit-success-p-function* (lambda () #t))
         (*eshell-set-exit-info-function* (lambda (status . rest) #f)))
      (let ((w (eshell/map-lines (lambda (s) (concat "<" s ">")))))
        (test-equal "map-lines output first line and keeps remainder"
          (list #t "two")
          (let ((r (eshell-output-object-to-target "one\ntwo" w)))
            (list r (eshell-map-lines-worker-current-line w))))
        (test-equal "map-lines prints completed lines and closes last"
          (list #t "four" "four")
          (let ((r (eshell-output-object-to-target "\nthree\nfour" w)))
            (let ((line (eshell-map-lines-worker-current-line w)))
              (eshell-close-target w "finished\n")
              (list r line
                    (eshell-map-lines-worker-current-line w)))))
        (test-equal "map-lines printed every line"
          "<one><two><three><four>"
          (%eshell-symbol-target-value sym))))))

(let ((sym (string->symbol "esh-worker-probe-map2")))
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (parameterize
        ((*eshell-current-handles*
          (eshell-create-handles sym 'overwrite))
         (*eshell-exit-success-p-function* (lambda () #t))
         (*eshell-set-exit-info-function* (lambda (status . rest) #f)))
      (let ((w (eshell/map-lines (lambda (x)
                                   (if (number? x)
                                       (number->string x)
                                       (concat "[" x "]"))))))
        (eshell-output-object-to-target 42 w)
        (eshell-output-object-to-target "a\nb\n" w)
        (eshell-close-target w "finished\n")
        (test-equal "map-lines applies non-string objects directly"
          "42[a][b]"
          (%eshell-symbol-target-value sym))))))

;;------------------------------------------------------------------
;; apply-lines worker
;;------------------------------------------------------------------

(let ((sym (string->symbol "esh-worker-probe-apply")))
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (parameterize
        ((*eshell-current-handles*
          (eshell-create-handles sym 'overwrite))
         (*eshell-exit-success-p-function* (lambda () #t))
         (*eshell-set-exit-info-function* (lambda (status . rest) #f)))
      (let ((w (eshell/apply-lines
                (lambda (a b) (concat a "-" b)))))
        (eshell-output-object-to-target "a\nb\n" w)
        (eshell-close-target w "finished\n")
        (test-equal "apply-lines calls the function with all lines"
          "a-b"
          (%eshell-symbol-target-value sym))))))

(test-equal "apply-lines close flushes a trailing partial line"
  (list '("a" "b" "c") "a-b-c")
  (let ((sym (string->symbol "esh-worker-probe-apply2")))
    (with-temp-buffer
      (set!major-mode 'eshell-mode)
      (parameterize
          ((*eshell-current-handles*
            (eshell-create-handles sym 'overwrite))
           (*eshell-exit-success-p-function* (lambda () #t))
           (*eshell-set-exit-info-function* (lambda (status . rest) #f)))
        (let ((got #f))
          (let ((w (eshell/apply-lines
                    (lambda args
                      (set! got args)
                      (string-join args "-")))))
            (eshell-output-object-to-target "a\nb\nc" w)
            (eshell-close-target w "finished\n")
            (list got (%eshell-symbol-target-value sym))))))))

(test-end "schemacs_eshell_esh_worker")
