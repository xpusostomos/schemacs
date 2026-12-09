;; Tests for `(schemacs external magit magit-bundle)': the two prefixes'
;; layouts, bundle creation and verification through the plumbing, the
;; tracked bundle's tag message and update, and the registrations.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;;--------------------------------------------------------------
(import
 (scheme base)
 (scheme read)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory with-current-buffer)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file file-exists-p)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs transient) transient--get-children)
 (only (schemacs lread) read-from-string)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-git-lines magit-git-output)
 (only (schemacs external magit magit-bundle)
       magit-bundle magit-bundle-create magit-git-bundle
       magit-bundle-create-tracked magit-bundle-update-tracked))

(define %repo (string-append (make-temp-file "magit-bundle-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "t@e")
  (sh "config" "user.name" "T")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "one\n" port)))
  (sh "add" "f.txt")
  (sh "commit" "-qm" "commit one"))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (top-group top)
  (list (plist-get (vector-ref top 1) ':description)
        (map child (vector-ref top 2))))

(define %bundle (string-append %repo "test.bundle"))

(test-begin "schemacs_external_magit_magit_bundle")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)
  (parameterize ((*magit-process-git-function* test-process-git))

    (test-equal "the bundle prefix's three actions"
      '(("Actions" ("c" "v" "l")))
      (map top-group (transient--get-children 'magit-bundle)))

    (test-equal "the create prefix's arguments and actions"
      '(("Arguments" ("-a" "-b" "-t" "-r" "-g" "-e" #f #f #f))
        ("Actions" ("c" "t" "u")))
      (map top-group (transient--get-children 'magit-bundle-create)))

    (test-equal "creating a bundle writes the file"
      '(#t 0)
      (list (begin (magit-git-bundle "create" %bundle "main" '())
                   (file-exists-p %bundle))
            (magit-git-bundle "verify" %bundle)))

    (test-equal "a tracked bundle's tag message is the alist"
      (list (cons 'file %bundle) (cons 'branch "main")
            (cons 'refs '()) (cons 'args '()))
      (begin
        (call-process "rm" #f #f #f "-f" %bundle)
        (magit-bundle-create-tracked %bundle "btag" "main" '() '())
        (car (read-from-string
              (magit-git-output "tag" "-l" "--format=%(contents)" "btag")))))

    (test-equal "updating the tracked bundle recreates it"
      #t
      (begin
        (call-process "rm" #f #f #f "-f" %bundle)
        (call-process "git" #f #f #f "commit" "-qm" "commit two"
                      "--allow-empty")
        (magit-bundle-update-tracked "btag")
        (file-exists-p %bundle)))

    (test-assert "every bundle command is registered"
      (and (command-record-named "magit-bundle-verify")
           (command-record-named "magit-bundle-list-heads")
           (command-record-named "magit-bundle-create-tracked")
           (command-record-named "magit-bundle-update-tracked")))))

(test-end "schemacs_external_magit_magit_bundle")
