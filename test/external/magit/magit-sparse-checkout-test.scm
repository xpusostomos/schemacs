;; Tests for `(schemacs external magit magit-sparse-checkout)': the
;; prefix's layout, the enabled predicate, the directory list and the
;; status header.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixture.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file make-directory)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs editfns) buffer-string)
 (only (schemacs command) command-record-named)
 (only (schemacs subr) with-temp-buffer)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs external magit magit-sparse-checkout)
       magit-sparse-checkout-enabled-p magit-sparse-checkout-directories
       magit-sparse-checkout-insert-header magit-sparse-checkout))

(define %repo (string-append (make-temp-file "magit-sparse-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (make-directory (string-append %repo "dir") #t)
  (call-with-output-file (string-append %repo "dir/f")
    (lambda (port) (display "x\n" port)))
  (call-with-output-file (string-append %repo "g")
    (lambda (port) (display "x\n" port)))
  (sh "add" ".")
  (sh "commit" "-qm" "one"))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(define (description v)
  (let ((d (plist-get (vector-ref v 1) ':description)))
    (cond ((string? d) d)
          ((procedure? d) 'fn)
          ((not d) #f)
          (else d))))

(test-begin "schemacs_external_magit_magit_sparse_checkout")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f)
               (*magit-process-git-function* test-process-git))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)

  (test-equal "a normal checkout is not sparse"
    #f
    (magit-sparse-checkout-enabled-p))

  (test-equal "the prefix's two groups"
    '("Arguments for enabling" "Actions")
    (map description (transient--get-children 'magit-sparse-checkout)))

  (sh "sparse-checkout" "init" "--cone")
  (sh "sparse-checkout" "set" "dir")

  (test-equal "after enabling, the predicate and the directory list"
    '(#t ("dir/"))
    (list (magit-sparse-checkout-enabled-p)
          (magit-sparse-checkout-directories)))

  (test-equal "the status header names the directory"
    "Sparse!   dir/\n"
    (with-temp-buffer
      (magit-sparse-checkout-insert-header)
      (buffer-string)))

  (sh "sparse-checkout" "disable")

  (test-equal "disabling clears the predicate"
    #f
    (magit-sparse-checkout-enabled-p))

  (test-assert "magit-sparse-checkout is a command"
    (and (command-record-named "magit-sparse-checkout") #t)))

(test-end "schemacs_external_magit_magit_sparse_checkout")
