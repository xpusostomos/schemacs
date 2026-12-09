;; Tests for `(schemacs external magit magit-bisect)': the prefix's
;; layout, the in-progress predicate and terms, the start assertions
;; and the registrations.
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
 (only (schemacs fileio) expand-file-name file-exists-p)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-git) magit-gitdir)
 (only (schemacs external magit magit-bisect)
       magit-bisect magit-bisect-in-progress-p magit-bisect-terms
       magit-bisect-start--assert))

(define %repo (string-append (make-temp-file "magit-bisect-test" #t) "/"))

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
  (sh "commit" "-qm" "commit one")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "two\n" port)))
  (sh "commit" "-qam" "commit two")
  ;; An unrelated root, for the merge-base assert.
  (sh "checkout" "-q" "--orphan" "other")
  (sh "commit" "-qm" "other root" "--allow-empty"))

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

(define (sub-group g)
  (list (description g) (map child (vector-ref g 2))))

(test-begin "schemacs_external_magit_magit_bisect")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)

  (test-equal "the bisect prefix's two groups"
    '((#f (group group))
      ("Actions" ("B" "g" "m" "k" "r" "s")))
    (map top-group (transient--get-children 'magit-bisect)))

  (test-equal "the first group's two subgroups"
    '(("Arguments" ("-n" "-p" #f #f))
      ("Actions" ("B" "s")))
    (map sub-group
         (vector-ref (car (transient--get-children 'magit-bisect)) 2)))

  (test-equal "no BISECT_LOG means not bisecting"
    #f
    (magit-bisect-in-progress-p))

  (test-equal "a BISECT_LOG file means bisecting"
    #t
    (begin
      (call-with-output-file (expand-file-name "BISECT_LOG" (magit-gitdir))
        (lambda (port) (display "log\n" port)))
      (magit-bisect-in-progress-p)))

  (test-equal "the terms are BISECT_TERMS' lines"
    '("bad" "good")
    (begin
      (call-with-output-file (expand-file-name "BISECT_TERMS" (magit-gitdir))
        (lambda (port) (display "bad\ngood\n" port)))
      (magit-bisect-terms)))

  (test-equal "an ancestor pair passes the assert"
    #t
    (guard (e (#t #f))
      (magit-bisect-start--assert "main" "main~1" '())
      #t))

  (test-assert "an unrelated good commit fails the assert"
    (guard (e (#t #t))
      (magit-bisect-start--assert "main" "other" '())
      #f))

  (test-assert "every bisect command is registered"
    (and (command-record-named "magit-bisect-start")
         (command-record-named "magit-bisect-reset")
         (command-record-named "magit-bisect-good")
         (command-record-named "magit-bisect-bad")
         (command-record-named "magit-bisect-mark")
         (command-record-named "magit-bisect-skip")
         (command-record-named "magit-bisect-run"))))

(test-end "schemacs_external_magit_magit_bisect")
