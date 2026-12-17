;; Tests for `(schemacs eshell esh-io)': GNU Emacs's
;; `lisp/eshell/esh-io.el'.  Expectations were measured on Emacs 31.1
;; with `(require 'esh-io)` and `(require 'esh-cmd)`; Emacs's nil is
;; `#f` (scalar) or `'()` (list) here, and `t` is `#t`.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) catch throw)
        (only (schemacs subr)
              with-temp-buffer error-message-string)
        (only (schemacs editfns)
              insert point point-min point-max goto-char buffer-string
              point-marker)
        (only (schemacs buffer)
              get-buffer-create buffer-name with-current-buffer
              current-buffer buffer-live-p erase-buffer buffer-local-value)
        (only (schemacs marker)
              marker-position marker-buffer set-marker)
        (only (schemacs files)
              make-temp-file delete-file get-file-buffer
              find-file-noselect buffer-file-read-only
              set!buffer-file-read-only insert-file-contents)
        (only (schemacs fns) mapcar nth %length identity)
        (only (schemacs data) aref aset)
        (only (schemacs hook-table) register-hook! unregister-hook!)
        (only (schemacs eshell esh-arg)
              eshell-parse-arguments eshell-parse-argument-hook
              *eshell-term-as-value-function*
              *eshell-current-argument* *eshell-current-quoted*
              *eshell-current-argument-plain*)
        (only (schemacs eshell esh-io)
              *eshell-number-of-handles* *eshell-output-handle*
              *eshell-error-handle* *eshell-print-queue-size*
              *eshell-buffered-print-size*
              *eshell-buffered-print-redisplay-throttle*
              *eshell-virtual-targets* *eshell-ensure-newline-p*
              eshell-redirection-operators-alist
              *eshell-current-handles*
              eshell-output-file-buffer set!eshell-output-file-buffer
              eshell-current-redirections set!eshell-current-redirections
              *eshell-interactive-print-function*
              *eshell-exit-success-p-function* *eshell-set-exit-info-function*
              *eshell-post-rewrite-command-function*
              eshell-post-rewrite-command-function
              set!eshell-post-rewrite-command-function
              eshell-io-initialize
              eshell-parse-redirection eshell-strip-redirections
              eshell--apply-redirections
              eshell-create-handles eshell-duplicate-handles
              eshell-protect-handles eshell-close-handles
              eshell-close-handle eshell-set-output-handle
              eshell-copy-output-handle eshell-set-all-output-handles
              eshell-kill-append eshell-clipboard-append
              eshell-interactive-output-p
              *eshell--buffered-print-queue*
              *eshell--buffered-print-current-size*
              *eshell--buffered-print-next-redisplay*
              eshell-print-queue eshell-print-queue-count
              eshell-print eshell-init-print-buffer eshell-flush
              eshell-buffered-print eshell-with-buffered-print
              eshell-error eshell-printn eshell-errorn
              eshell--output-maybe-n eshell-print-maybe-n
              eshell-error-maybe-n
              eshell-generic-target-p eshell-generic-target--eieio-childp
              <eshell-generic-target>
              eshell-function-target eshell-function-target-p
              eshell-function-target-create
              eshell-function-target-output-function
              eshell-function-target-close-function
              eshell-get-target eshell-close-target
              eshell-send-eof-to-target eshell-output-object-to-target
              eshell-target-line-oriented-p
              eshell-output-region-to-target
              eshell-output-object eshell-maybe-output-newline
              %eshell-symbol-target-value)
        (only (schemacs eshell esh-var) eshell/setq))

(test-begin "schemacs_eshell_esh_io")

;;------------------------------------------------------------------
;; Options and data
;;------------------------------------------------------------------

(test-equal "option defaults"
  (list 3 1 2 2048 0.025)
  (list (*eshell-number-of-handles*) (*eshell-output-handle*)
        (*eshell-error-handle*) (*eshell-buffered-print-size*)
        (*eshell-buffered-print-redisplay-throttle*)))

(test-equal "virtual target names and pass-mode flags"
  '(("/dev/null" "/dev/eshell" "/dev/kill" "/dev/clip")
    (#t #f #t #t))
  (list (map car (*eshell-virtual-targets*))
        (mapcar (lambda (e) (nth 2 e)) (*eshell-virtual-targets*))))

(test-equal "redirection operator alist"
  '(( "<" . input) (">" . overwrite) (">>" . append) (">>>" . insert))
  eshell-redirection-operators-alist)

;;------------------------------------------------------------------
;; Targets
;;------------------------------------------------------------------

(test-equal "line-oriented predicate"
  (list #t #f #f)
  (list (eshell-target-line-oriented-p #t)
        (eshell-target-line-oriented-p 'foo)
        (eshell-target-line-oriented-p
         (eshell-function-target-create (lambda (_) #f)))))

(test-equal "generic target predicates"
  (list #t #t #f)
  (let ((x (eshell-function-target-create (lambda (_) #f))))
    (list (eshell-generic-target-p x)
          (eshell-function-target-p x)
          (eshell-generic-target-p "x"))))

(test-equal "invalid redirection target"
  "Invalid redirection target: 5"
  (guard (e (else (error-message-string e)))
    (eshell-get-target 5)))

(test-equal "the null virtual device answers nil and makes no buffer"
  #f
  (eshell-get-target "/dev/null" 'overwrite))

(test-equal "symbol target: first raw value, later concatenated strings"
  (list 42 42
        "x" "42x"
        "5" "42x5")
  (begin
    (eshell-get-target 'eshell-io-probe-sym 'overwrite)
    (let* ((r1 (eshell-output-object-to-target 42 'eshell-io-probe-sym))
           (v1 (%eshell-symbol-target-value 'eshell-io-probe-sym))
           (r2 (eshell-output-object-to-target "x" 'eshell-io-probe-sym))
           (v2 (%eshell-symbol-target-value 'eshell-io-probe-sym))
           (r3 (eshell-output-object-to-target 5 'eshell-io-probe-sym))
           (v3 (%eshell-symbol-target-value 'eshell-io-probe-sym)))
      (list r1 v1 r2 v2 r3 v3))))

(test-equal "symbol target resets on overwrite"
  (list #f "n")
  (begin
    (eshell-get-target 'eshell-io-probe-sym 'overwrite)
    (list (%eshell-symbol-target-value 'eshell-io-probe-sym)
          (eshell-output-object-to-target "n" 'eshell-io-probe-sym))))

(test-equal "symbol target shares the variable binding setq writes"
  (list "abc" "abcd")
  (begin
    (eshell/setq "eshell-io-shared-probe" "abc")
    (let ((before (%eshell-symbol-target-value 'eshell-io-shared-probe)))
      (eshell-output-object-to-target "d" 'eshell-io-shared-probe)
      (list before
            (%eshell-symbol-target-value 'eshell-io-shared-probe)))))

(test-equal "buffer target overwrite, append and insert"
  (list "42foo" 3 "42foo" 6 6 6 6)
  (let* ((b (get-buffer-create " *io-target-buffer*"))
         (m (eshell-get-target b 'overwrite)))
    (with-current-buffer b (insert "foo"))
    (eshell-output-object-to-target 42 m)
    (let* ((s1 (with-current-buffer b (buffer-string)))
           (p1 (marker-position m))
           (m2 (eshell-get-target b 'append))
           (s2 (with-current-buffer b (buffer-string)))
           (p2 (with-current-buffer b (point)))
           (mp2 (marker-position m2))
           (m3 (eshell-get-target b 'insert))
           (p3 (with-current-buffer b (point)))
           (mp3 (marker-position m3)))
      (list s1 p1 s2 p2 mp2 p3 mp3))))

(test-equal "marker target inserts and moves"
  (list "42foo" 3)
  (let* ((b (get-buffer-create " *io-target-marker*"))
         (m (begin (with-current-buffer b (erase-buffer) (insert "foo")
                     (goto-char 1) (point-marker)))))
    (eshell-output-object-to-target 42 m)
    (list (with-current-buffer b (buffer-string))
          (marker-position m))))

(test-equal "interactive target stringifies through the seam"
  (list #f '("abc" "42") #f)
  (let ((out '()))
    (parameterize ((*eshell-interactive-print-function*
                    (lambda (s) (set! out (cons s out)) #f)))
      (let ((r1 (eshell-output-object-to-target 42 #t))
            (r2 (eshell-output-object-to-target "abc" #t))
            (r3 (eshell-close-target #t #t)))
        (list r1 out r3)))))

(test-equal "function target output and close (concrete)"
  (list '("OUT:a" "OUT:b" "CLOSE:f" "CLOSE:t") #f)
  (let ((log '()))
    (let ((ft (eshell-function-target-create
               (lambda (x) (set! log (cons (string-append "OUT:" x) log)))
               (lambda (s)
                 (set! log (cons (string-append "CLOSE:"
                                                (if s "t" "f"))
                                 log))))))
      (eshell-output-object-to-target "a" ft)
      (eshell-output-object-to-target "b" ft)
      (eshell-send-eof-to-target ft)
      (eshell-close-target ft #t)
      (list (reverse log)
            (eshell-function-target-close-function
             (eshell-function-target-create (lambda (_) #f)))))))

(test-equal "region output to function target"
  (list "hello")
  (let ((log '()))
    (let ((ft (eshell-function-target-create
               (lambda (x) (set! log (cons x log))))))
      (with-temp-buffer
        (insert "hello")
        (eshell-output-region-to-target (point-min) (point-max) ft))
      (reverse log))))

(test-equal "string file target writes, saves and kills the buffer"
  (list "hello" #t #f)
  (let* ((path (make-temp-file "eshell-io-target-"))
         (m (eshell-get-target path 'overwrite))
         (b (marker-buffer m))
         (ofb (buffer-local-value b 'eshell-output-file-buffer)))
    (eshell-output-object-to-target "hello" m)
    (eshell-close-target m #t)
    (let ((live (buffer-live-p b))
          (content (with-temp-buffer
                     (insert-file-contents path)
                     (buffer-string))))
      (delete-file path)
      (list content ofb live))))

(test-equal "read-only file target signals"
  "Cannot write to read-only file `PATH'"
  (let* ((path (make-temp-file "eshell-io-ro-"))
         (b (find-file-noselect path)))
    (set!buffer-file-read-only b #t)
    (let ((msg (guard (e (else (error-message-string e)))
                 (eshell-get-target path 'overwrite))))
      (delete-file path)
      (if (string=? msg (string-append "Cannot write to read-only file `" path "'"))
          "Cannot write to read-only file `PATH'"
          msg))))

;;------------------------------------------------------------------
;; Handles
;;------------------------------------------------------------------

(test-equal "create handles: separate stderr"
  (list #f #t #t 1 1 #f)
  (let* ((b1 (get-buffer-create " *io-h1*"))
         (b2 (get-buffer-create " *io-h2*"))
         (h (eshell-create-handles b1 'overwrite b2 'append)))
    (list (aref h 0)
          (cadr (aref h 1))
          (cadr (aref h 2))
          (cdar (aref h 1))
          (cdar (aref h 2))
          (eq? (car (aref h 1)) (car (aref h 2))))))

(test-equal "create handles: shared default target"
  (list 3 #t #t 2 2 #t)
  (let* ((b1 (get-buffer-create " *io-h3*"))
         (h (eshell-create-handles b1 'insert)))
    (list (%length h)
          (cadr (aref h 1))
          (cadr (aref h 2))
          (cdar (aref h 1))
          (cdar (aref h 2))
          (eq? (car (aref h 1)) (car (aref h 2))))))

(test-equal "duplicate, protect and close refcounts"
  (list 2 4 4 4 6 4 2 #f)
  (let* ((log '())
         (ft (eshell-function-target-create
              (lambda (x) (set! log (cons (list 'out x) log)))
              (lambda (s) (set! log (cons (list 'close s) log)))))
         (h (parameterize
                ((*eshell-virtual-targets*
                  (cons (list "/dev/io-ft" ft #f) (*eshell-virtual-targets*))))
              (eshell-create-handles "/dev/io-ft" 'insert)))
         (c0 (cdar (aref h 1)))
         (h2 (eshell-duplicate-handles h))
         (c2 (list (cdar (aref h 1)) (cdar (aref h2 1))))
         (h3 (eshell-duplicate-handles h #t))
         (c3 (cdar (aref h3 1)))
         (p3 (begin (eshell-protect-handles h3) (cdar (aref h3 1))))
         (after3 (begin
                   (parameterize ((*eshell-current-handles* h3)
                                  (*eshell-exit-success-p-function* (lambda () #t)))
                     (eshell-close-handles))
                   (cdar (aref h3 1))))
         (afterh (begin
                   (parameterize ((*eshell-current-handles* h)
                                  (*eshell-exit-success-p-function* (lambda () #t)))
                     (eshell-close-handles))
                   (cdar (aref h 1)))))
    (list c0 (car c2) (cadr c2) c3 p3 after3 afterh
          (if (pair? log) #t #f))))

(test-equal "closing to zero calls close once with status"
  (list '((close #t)) 0 '())
  (let* ((log '())
         (ft (eshell-function-target-create
              (lambda (x) #f)
              (lambda (s) (set! log (cons (list 'close s) log)))))
         (h (parameterize
                ((*eshell-virtual-targets*
                  (cons (list "/dev/io-ft2" ft #f) (*eshell-virtual-targets*))))
              (eshell-create-handles "/dev/io-ft2" 'insert))))
    (let ((h2 (eshell-duplicate-handles h)))
      ;; Close h first: 4 -> 2; then h2: 2 -> 0 and the target closes.
      (parameterize ((*eshell-current-handles* h)
                     (*eshell-exit-success-p-function* (lambda () #t)))
        (eshell-close-handles))
      (parameterize ((*eshell-current-handles* h2)
                     (*eshell-exit-success-p-function* (lambda () #t)))
        (eshell-close-handles)))
    (list (reverse log)
          (cdar (aref h 1))
          (caar (aref h 1)))))

(test-equal "set-output-handle append, overwrite and dedupe"
  (list (list 1 2 #t)
        (list 1 1 #f)
        (list 1 1 #f))
  (let* ((ft (eshell-function-target-create (lambda (_) #f)))
         (ft2 (eshell-function-target-create (lambda (_) #f))))
    (parameterize ((*eshell-virtual-targets*
                    (list (list "/dev/io-a" ft #f)
                          (list "/dev/io-b" ft2 #f))))
      (let ((h (eshell-create-handles "/dev/io-a" 'insert)))
    (list (list (%length (caar (aref h 1)))
                (cdar (aref h 1)) (cadr (aref h 1)))
          (begin
            (eshell-set-output-handle 1 'append "/dev/io-b" h)
            (list (%length (caar (aref h 1)))
                  (cdar (aref h 1)) (cadr (aref h 1))))
          (begin
            (eshell-set-output-handle 1 'overwrite "/dev/io-b" h)
            (list (%length (caar (aref h 1)))
                  (cdar (aref h 1)) (cadr (aref h 1)))))))))

(test-equal "copy-output-handle shares targets and preserves default"
  (list #t 3 3 #t)
  (let* ((ft (eshell-function-target-create (lambda (_) #f)))
         (ft2 (eshell-function-target-create (lambda (_) #f))))
    (parameterize ((*eshell-virtual-targets*
                    (list (list "/dev/io-c" ft #f)
                          (list "/dev/io-d" ft2 #f))))
      (let ((h (eshell-create-handles "/dev/io-c" 'insert)))
        (eshell-set-output-handle 1 'append "/dev/io-d" h)
        (eshell-set-output-handle 1 'append "/dev/io-c" h)
        (let ((h2 (eshell-duplicate-handles h)))
          (eshell-copy-output-handle 2 1 h2)
          (list (eq? (car (aref h2 1)) (car (aref h2 2)))
                (cdar (aref h2 1))
                (cdar (aref h2 2))
                (cadr (aref h2 2))))))))

(test-equal "set-all-output-handles"
  (list #t 1 2 2)
  (let* ((ft (eshell-function-target-create (lambda (_) #f)))
         (ft2 (eshell-function-target-create (lambda (_) #f))))
    (parameterize ((*eshell-virtual-targets*
                    (list (list "/dev/io-e" ft #f)
                          (list "/dev/io-f" ft2 #f))))
      (let ((h (eshell-create-handles "/dev/io-e" 'insert
                                      "/dev/io-f" 'append)))
        (eshell-set-all-output-handles 'append "/dev/io-f" h)
        (list (eq? (car (aref h 1)) (car (aref h 2)))
              (%length (caar (aref h 1)))
              (cdar (aref h 1))
              (cdar (aref h 2)))))))

(test-equal "interactive-output-p"
  (list #f #f #t #t #t)
  (let ((hbuf (eshell-create-handles (get-buffer-create " *io-inter*") 'insert))
        (ht (eshell-create-handles #t 'insert)))
    (list (eshell-interactive-output-p 1 hbuf)
          (eshell-interactive-output-p 'all hbuf)
          (eshell-interactive-output-p 1 ht)
          (eshell-interactive-output-p 2 ht)
          (eshell-interactive-output-p 'all ht))))

(test-equal "eshell-close-handles returns nil and uses the current handles"
  #f
  (let* ((log '())
         (ft (eshell-function-target-create (lambda (_) #f)))
         (h (parameterize
                ((*eshell-virtual-targets*
                  (cons (list "/dev/io-g" ft #f) (*eshell-virtual-targets*))))
              (eshell-create-handles "/dev/io-g" 'insert))))
    (parameterize ((*eshell-current-handles* h)
                   (*eshell-exit-success-p-function* (lambda () #t)))
      (eshell-close-handles))))

(test-equal "eshell-close-handles obsolete arguments call set-exit-info"
  (list '(0 res) '((close #f)))
  (let* ((log '())
         (seen #f)
         (ft (eshell-function-target-create
              (lambda (_) #f)
              (lambda (s) (set! log (cons (list 'close s) log)))))
         (h0 (parameterize
                 ((*eshell-virtual-targets*
                   (cons (list "/dev/io-h" ft #f) (*eshell-virtual-targets*))))
               (eshell-create-handles "/dev/io-h" 'insert))))
    (parameterize ((*eshell-exit-success-p-function* (lambda () #f))
                   (*eshell-set-exit-info-function*
                    (lambda (status result)
                      (set! seen (list status result))))
                   (*eshell-current-handles* h0))
      (eshell-close-handles 0 (list 'old 'res) h0))
    (list seen (reverse log))))

;;------------------------------------------------------------------
;; Redirections
;;------------------------------------------------------------------

(test-equal "strip-redirections turns redirections into ignore forms"
  '(#t
    ((ignore (eshell-set-output-handle 1 'overwrite file))
     (eshell-copy-output-handle 2 1)
     (ignore (eshell-set-all-output-handles 'append f2)))
    (cmd))
  (with-temp-buffer
    (set!eshell-current-redirections #f)
    (parameterize ((*eshell-term-as-value-function* identity))
      (let ((terms (list 'cmd
                         '(eshell-set-output-handle 1 'overwrite) 'file
                         '(eshell-copy-output-handle 2 1)
                         '(eshell-set-all-output-handles 'append) 'f2)))
        (let ((result (eshell-strip-redirections terms)))
          (list (equal? result
                        '((ignore (eshell-set-output-handle 1 'overwrite file))
                          (eshell-copy-output-handle 2 1)
                          (ignore (eshell-set-all-output-handles 'append f2))))
                result
                terms))))))

(test-equal "eshell--apply-redirections wraps in progn only when redirections exist"
  (list '(progn (ignore 1) (ignore 2) cmd) 'cmd)
  (list
   (with-temp-buffer
     (set!eshell-current-redirections '((ignore 1) (ignore 2)))
     (eshell--apply-redirections 'cmd))
   (with-temp-buffer
     (set!eshell-current-redirections #f)
     (eshell--apply-redirections 'cmd))))

(test-equal "parse-redirection forms via eshell-parse-arguments"
  (list
   '((eshell-concat #f "c" "m" "d" " ")
     (eshell-set-output-handle 1 (quote overwrite))
     (eshell-concat #f "f" "i" "l" "e"))
   '((eshell-concat #f "c" "m" "d" " ")
     (eshell-set-output-handle 2 (quote append))
     (eshell-concat #f "f" "i" "l" "e"))
   '((eshell-concat #f eshell-copy-output-handle 2 1))
   '((eshell-concat #f "c" "m" "d" " ")
     (eshell-set-all-output-handles (quote overwrite))
     (eshell-concat #f "f" "i" "l" "e"))
   '((eshell-concat #f "c" "m" "d" " ")
     (eshell-copy-output-handle eshell-error-handle eshell-output-handle)
     (eshell-operator "|")
     (eshell-concat #f "c" "a" "t"))
   '((eshell-concat #f "c" "m" "d" " ")
     (eshell-set-output-handle 1 (quote insert))
     (eshell-concat #f "f" "i" "l" "e"))
   '((eshell-concat #f "c" "m" "d" " ")
     (eshell-set-output-handle 1 (quote overwrite)))
   "Eshell does not support input redirection")
  (let ((parse
         (lambda (s)
           (with-temp-buffer
             (insert s)
             (goto-char (point-min))
             (parameterize
                 ((eshell-parse-argument-hook
                   (list eshell-parse-redirection))
                  (*eshell-current-argument* #f)
                  (*eshell-current-quoted* #f)
                  (*eshell-current-argument-plain* #f))
               (eshell-parse-arguments (point-min) (point-max)))))))
    (append
     (mapcar (lambda (s) (guard (e (else #f)) (parse s)))
             '("cmd > file" "cmd 2>> file" "cmd 2>&1" "cmd &> file"
               "cmd |& cat" "cmd >>> file" "cmd >"))
     (list (guard (e (else (error-message-string e)))
             (parse "cmd < file"))))))

(test-equal "parse-redirection ignores quoted arguments"
  (list #f 1)
  (with-temp-buffer
    (insert ">")
    (goto-char 1)
    (parameterize ((*eshell-current-quoted* #t)
                   (*eshell-current-argument-plain* #f)
                   (*eshell-current-argument* #f))
      (list (eshell-parse-redirection) (point)))))

;;------------------------------------------------------------------
;; Buffered printing and output helpers
;;------------------------------------------------------------------

(define (collector-handles)
  (let* ((log '())
         (ft (eshell-function-target-create
              (lambda (x) (set! log (cons x log)))))
         (h (parameterize
                ((*eshell-virtual-targets*
                  (cons (list "/dev/io-coll" ft #f) (*eshell-virtual-targets*))))
              (eshell-create-handles "/dev/io-coll" 'insert))))
    (values h
            (lambda () (reverse log))
            (lambda () (set! log '())))))

(test-equal "buffered print queues, flushes and resets"
  (list '() '("ab") '("x") '("xy"))
  (let-values (((h get clear) (collector-handles)))
    (parameterize ((*eshell-current-handles* h))
      (eshell-init-print-buffer)
      (eshell-buffered-print "a" "b")
      (let ((queued (get)))
        (eshell-flush)
        (let ((after (get)))
          (clear)
          (eshell-with-buffered-print
            (eshell-buffered-print "x"))
          (let ((one (get)))
            (clear)
            (eshell-with-buffered-print
              (eshell-buffered-print "xy"))
            (list queued after one (get))))))))

(test-equal "buffered print auto-flushes past the size"
  (list '() '("123") '("123"))
  (let-values (((h get clear) (collector-handles)))
    (parameterize ((*eshell-current-handles* h)
                   (*eshell-buffered-print-size* 2))
      (let ((inside '()))
        (eshell-with-buffered-print
          (eshell-buffered-print "12")
          (set! inside (list (get)))
          (eshell-buffered-print "3")
          (set! inside (append inside (list (get)))))
        (list (car inside) (cadr inside) (get))))))

(test-equal "with-buffered-print flushes even on error"
  '("queued")
  (let-values (((h get clear) (collector-handles)))
    (parameterize ((*eshell-current-handles* h))
      (guard (e (else #f))
        (eshell-with-buffered-print
          (eshell-buffered-print "queued")
          (error "boom")))
      (get))))

(test-equal "print and printn call the output target"
  (list '("f" "\n") '("f" "\n"))
  (let-values (((h get clear) (collector-handles)))
    (parameterize ((*eshell-current-handles* h))
      (eshell-printn "f")
      (let ((a (get)))
        (clear)
        (eshell-print "f")
        (eshell-print "\n")
        (list a (get))))))

(test-equal "error and errorn call the error target"
  (list '("e" "\n") '("e" "\n"))
  (let* ((log '())
         (ft (eshell-function-target-create
              (lambda (x) (set! log (cons x log)))))
         (h (parameterize
                ((*eshell-virtual-targets*
                  (cons (list "/dev/io-err" ft #f) (*eshell-virtual-targets*))))
              (eshell-create-handles (get-buffer-create " *io-out-discard*")
                                     'insert "/dev/io-err" 'insert))))
    (parameterize ((*eshell-current-handles* h))
      (eshell-errorn "e")
      (let ((a (reverse log)))
        (set! log '())
        (eshell-error "e")
        (eshell-error "\n")
        (list a (reverse log))))))

(test-equal "ensure-newline-p appends a newline for line-oriented targets"
  (list '("c" "\n") '("c" "\n") '("d\n") '("e"))
  (let ((out '()))
    (parameterize ((*eshell-current-handles* (eshell-create-handles #t 'insert))
                   (*eshell-ensure-newline-p* #t)
                   (*eshell-interactive-print-function*
                    (lambda (s) (set! out (cons s out)) #f)))
      (eshell-print-maybe-n "c")
      (let ((a (reverse out)))
        (set! out '())
        (eshell--output-maybe-n "c" 1)
        (let ((b (reverse out)))
          (set! out '())
          (eshell-print-maybe-n "d\n")
          (let ((c (reverse out)))
            (set! out '())
            (parameterize ((*eshell-ensure-newline-p* #f))
              (eshell-print-maybe-n "e"))
            (list a b c (reverse out))))))))

(test-equal "eshell-output-object goes to all targets of a handle"
  '("A" "B")
  (let ((log '()))
    (let* ((fa (eshell-function-target-create
                (lambda (x) (set! log (cons (string-append "A" x) log)))))
           (fb (eshell-function-target-create
                (lambda (x) (set! log (cons (string-append "B" x) log))))))
      (parameterize ((*eshell-virtual-targets*
                      (list (list "/dev/io-ta" fa #f)
                            (list "/dev/io-tb" fb #f))))
        (let ((h (eshell-create-handles "/dev/io-ta" 'insert)))
          (eshell-set-output-handle 1 'append "/dev/io-ta" h)
          (eshell-set-output-handle 1 'append "/dev/io-tb" h)
          (eshell-output-object "" 1 h))
        (reverse log)))))

;;------------------------------------------------------------------
;; eshell-io-initialize
;;------------------------------------------------------------------

(test-equal "eshell-io-initialize installs its local hooks and post-rewrite wrapper"
  (list #t '(progn (ignore 1) cmd)
        '("cmd" (eshell-set-output-handle 1 (quote overwrite)) "file"))
  (with-temp-buffer
    (let ((dummy-hook (make-parameter '())))
      (register-hook! 'eshell-pre-rewrite-command-hook
                      (lambda (_) (dummy-hook))
                      (lambda (_ v) (dummy-hook v))
                      dummy-hook)
      (guard (e (else (begin
                        (unregister-hook! 'eshell-pre-rewrite-command-hook)
                        (raise e))))
        (insert "cmd > file")
        (goto-char (point-min))
        (eshell-io-initialize)
        (let* ((hooked? (procedure? eshell-parse-redirection))
               (form (parameterize
                         ((*eshell-current-argument* #f)
                          (*eshell-current-quoted* #f)
                          (*eshell-current-argument-plain* #f))
                       (eshell-parse-arguments (point-min) (point-max))))
               (wrapped (begin
                          (set!eshell-current-redirections '((ignore 1)))
                          ((eshell-post-rewrite-command-function) 'cmd))))
          (unregister-hook! 'eshell-pre-rewrite-command-hook)
          (list hooked? wrapped form))))))

(test-end "schemacs_eshell_esh_io")
