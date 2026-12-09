;; Tests for `(schemacs external magit magit-pull)': the prefix's
;; layout and descriptions, the argument reader, `magit-pull--upstreams'
;; in a repository with no upstream, and the command registrations.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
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
 (only (schemacs files) make-temp-file)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-pull)
       magit-pull magit-pull-arguments magit-pull--upstreams))

(define %repo (string-append (make-temp-file "magit-pull-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "t@e")
  (sh "config" "user.name" "T"))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (description top)
  (let ((v (plist-get (vector-ref top 1) ':description)))
    (cond ((string? v) v)
          ((procedure? v) 'fn)
          ((not v) #f)
          (else v))))

(define (top-group top)
  (list (description top) (map child (vector-ref top 2))))

(test-begin "schemacs_external_magit_magit_pull")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)

  (test-equal "the pull prefix's six groups"
    '((fn ("-f" "-r" "-A" "-F"))
      (fn ("p" "u" "e"))
      (fn ("U"))
      ("Fetch from" ("f" "F"))
      ("Fetch" ("o" "s" "m"))
      ("Configure" ("r" "C")))
    (map top-group (transient--get-children 'magit-pull)))

  (test-equal "the arguments reader is nil outside the transient"
    '()
    (magit-pull-arguments))

  (test-equal "a branch with no upstream has no upstream pair"
    #f
    (magit-pull--upstreams))

  (test-assert "every pull command is registered"
    (and (command-record-named "magit-pull-branch")
         (command-record-named "magit-pull-from-pushremote")
         (command-record-named "magit-pull-from-upstream")
         (command-record-named "magit-pull-into-upstream"))))

(test-end "schemacs_external_magit_magit_pull")
