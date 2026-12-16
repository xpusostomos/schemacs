;; Tests for `(schemacs eshell em-script)': GNU Emacs's
;; `lisp/eshell/em-script.el'.  Expectations marked Emacs were measured
;; on installed GNU Emacs 31.1 (`emacs -Q --batch`).

(import (scheme base) (scheme write) (scheme file)
        (only (guile) catch)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer) current-buffer hook-value)
        (only (schemacs editfns) buffer-string)
        (only (schemacs files) expand-file-name)
        (only (schemacs print) *standard-output*)
        (only (schemacs eshell em-basic) eshell/echo)
        (only (schemacs eshell em-script)
              eshell-script-load-hook *eshell-login-script* *eshell-rc-script*
              eshell-script-initialize eshell-run-startup-scripts
              eshell--source-file eshell-execute-file
              eshell-princ-target-p eshell-princ-target-create
              eshell-princ-target-printcharfun *eshell-command-line-args-left*
              eshell-batch-file eshell/source eshell/.)
        (only (schemacs eshell esh-io)
              eshell-output-object-to-target eshell-target-line-oriented-p
              eshell-close-target %eshell-symbol-target-value)
        (only (schemacs eshell esh-ext) eshell-interpreter-alist)
        (only (schemacs eshell esh-cmd) eshell-complex-commands)
        (only (schemacs eshell esh-mode)
              *eshell-directory-name* eshell-after-initialize-hook))

(test-begin "schemacs_eshell_em_script")

(define (with-script-file content thunk)
  (let ((file "/tmp/eshell-em-script-test-file"))
    (dynamic-wind
      (lambda ()
        (call-with-output-file file
          (lambda (p) (display content p))))
      (lambda () (thunk file))
      (lambda ()
        (when (file-exists? file) (delete-file file))))))

(test-assert "script options and hook defaults"
  (and (eq? (eshell-script-load-hook) '())
       (string=? (*eshell-login-script*)
                 (expand-file-name "login" (*eshell-directory-name*)))
       (string=? (*eshell-rc-script*)
                 (expand-file-name "profile" (*eshell-directory-name*)))))

(test-equal "eshell-execute-file runs a script to the current buffer"
  "hibye"
  (with-script-file
   "echo hi\necho bye"
   (lambda (file)
     (parameterize ((current-error-port (open-output-string)))
       (with-temp-buffer
         (eshell-execute-file file #f #t)
         (buffer-string))))))

(test-equal "eshell-execute-file passes script args"
  "6"
  (with-script-file "+ $@*"
    (lambda (file)
      (parameterize ((current-error-port (open-output-string)))
        (with-temp-buffer
          (eshell-execute-file file '(1 2 3) #t)
          (buffer-string))))))

(test-equal "eshell-execute-file redirects to an output file"
  "hibyeinitial"
  (with-script-file
   "echo hi\necho bye"
   (lambda (file)
     (let ((outfile "/tmp/eshell-em-script-test-out"))
       (dynamic-wind
         (lambda ()
           (call-with-output-file outfile
             (lambda (p) (display "initial" p))))
         (lambda ()
           (parameterize ((current-error-port (open-output-string)))
             (eshell-execute-file file #f outfile))
           (call-with-input-file outfile
             (lambda (p)
               (let loop ((cs '()))
                 (let ((c (read-char p)))
                   (if (eof-object? c)
                       (list->string (reverse cs))
                       (loop (cons c cs))))))))
         (lambda ()
           (when (file-exists? outfile) (delete-file outfile))))))))

(test-equal "eshell-execute-file redirects to a symbol target"
  "hibye"
  (with-script-file
   "echo hi\necho bye"
   (lambda (file)
     (parameterize ((current-error-port (open-output-string)))
       (eshell-execute-file file #f 'eshell-em-script-test-output))
     (%eshell-symbol-target-value 'eshell-em-script-test-output))))

(test-equal "eshell-princ-target methods"
  (list #t #t #f "abc")
  (with-temp-buffer
    (let ((target (eshell-princ-target-create (current-buffer))))
      (eshell-output-object-to-target "abc" target)
      (list (eshell-princ-target-p target)
            (eshell-target-line-oriented-p target)
            (eshell-close-target target #f)
            (buffer-string)))))

(test-assert "eshell-script-initialize sets local state and hook"
  (with-temp-buffer
    (eshell-script-initialize)
    (and (pair? (eshell-interpreter-alist))
         (procedure? (caar (eshell-interpreter-alist)))
         (equal? (list (car (eshell-complex-commands))
                       (cadr (eshell-complex-commands)))
                 '("source" "."))
         (member "ls" (eshell-complex-commands))
         (memq eshell-run-startup-scripts
               (hook-value eshell-after-initialize-hook)))))

(define (catch-replace-form thunk)
  (with-temp-buffer
    (catch 'eshell-replace-command
      thunk
      (lambda (key val) val))))

(test-assert "eshell/source throws an eshell-replace-command with subcommand"
  (let ((v (with-script-file
             "echo hi"
             (lambda (file)
               (catch-replace-form (lambda () (eshell/source file)))))))
    (and (pair? v)
         (eq? (car v) 'let)
         (let ((cmd (caddr v)))
           (and (pair? cmd)
                (eq? (car cmd) 'eshell-as-subcommand))))))

(test-assert "eshell/. throws an eshell-replace-command"
  (let ((v (with-script-file
             "echo hi"
             (lambda (file)
               (catch-replace-form (lambda () (eshell/. file)))))))
    (and (pair? v)
         (eq? (car v) 'let)
         (let ((cmd (caddr v)))
           (and (pair? cmd)
                (not (eq? (car cmd) 'eshell-as-subcommand)))))))

(test-equal "eshell-batch-file writes the script output"
  "hi\n"
  (with-script-file
   "echo hi"
   (lambda (file)
     (let ((port (open-output-string)))
       (parameterize ((*eshell-command-line-args-left* (list file))
                      (*standard-output* port))
         (eshell-batch-file))
       (get-output-string port)))))

(test-equal "eshell-run-startup-scripts does nothing when scripts are nil"
  #f
  (parameterize ((*eshell-login-script* #f)
                 (*eshell-rc-script* #f))
    (eshell-run-startup-scripts)))

(test-end)
