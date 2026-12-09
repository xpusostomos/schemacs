;; Tests for `(schemacs external magit magit-subtree)': the three
;; prefixes' layouts, the prefix reader and the command registrations.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixture.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display> test-display-script
       set!test-display-script)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file make-directory)
 (only (schemacs fileio) expand-file-name)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs subr) error-message-string)
 (only (schemacs fns) string-search)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs external magit magit-subtree)
       magit-subtree magit-subtree-import magit-subtree-export
       magit-subtree-read-prefix magit-subtree-prefix
       magit-subtree-arguments))

(define %repo (string-append (make-temp-file "magit-subtree-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (call-with-output-file (string-append %repo "f")
    (lambda (port) (display "x\n" port)))
  (sh "add" "f")
  (sh "commit" "-qm" "one")
  (make-directory (string-append %repo "sub") #t))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(define (description v)
  (let ((d (plist-get (vector-ref v 1) ':description)))
    (cond ((string? d) d)
          ((procedure? d) 'fn)
          ((not d) #f)
          (else d))))

(define (with-keys keys thunk)
  (let ((script (test-display-script %test-display)))
    (set!test-display-script %test-display keys)
    (let ((answer (thunk)))
      (set!test-display-script %test-display script)
      answer)))

(test-begin "schemacs_external_magit_magit_subtree")

(parameterize ((current-display %test-display))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    (test-equal "the subtree prefix's one group"
      '("Subtree actions")
      (map description (transient--get-children 'magit-subtree)))

    (test-equal "the import prefix's two groups"
      '("Arguments" "Subtree import actions")
      (map description (transient--get-children 'magit-subtree-import)))

    (test-equal "the export prefix's two groups"
      '("Arguments" "Subtree export actions")
      (map description (transient--get-children 'magit-subtree-export)))

    (test-equal "the reader accepts a relative default"
      "sub"
      (with-keys (list 13)
                 (lambda ()
                   (magit-subtree-read-prefix "Add subtree" "sub"))))

    (test-assert "the reader refuses a directory outside the repository"
      (guard (e (else (and (error-message-string e)
                           (string-search "isn't inside the repository"
                           (error-message-string e)))))
        (with-keys (list 13)
                   (lambda ()
                     (magit-subtree-read-prefix "Add subtree" "/")))
        #f))

    (test-equal "no transient is set up, so the arguments are empty"
      '()
      (magit-subtree-arguments 'magit-subtree-import))

    (test-assert "magit-subtree is a command"
      (and (command-record-named "magit-subtree") #t))
    (test-assert "the six subtree commands are registered"
      (and (command-record-named "magit-subtree-add")
           (command-record-named "magit-subtree-add-commit")
           (command-record-named "magit-subtree-merge")
           (command-record-named "magit-subtree-pull")
           (command-record-named "magit-subtree-push")
           (command-record-named "magit-subtree-split")
           #t))))

(test-end "schemacs_external_magit_magit_subtree")
