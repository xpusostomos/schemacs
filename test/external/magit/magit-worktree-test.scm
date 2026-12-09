;; Tests for `(schemacs external magit magit-worktree)': the prefix's
;; layout, the option standards, the directory reader and the section
;; keymap.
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
 (only (schemacs files) make-temp-file expand-file-name)
 (only (schemacs callproc) call-process)
 (only (schemacs env) getenv)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs keymap) lookup-key)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-worktree)
       magit-worktree *magit-read-worktree-directory-function*
       *magit-read-worktree-offsite-directory*
       magit-read-worktree-directory-sibling magit-read-worktree-directory
       magit-read-worktree-directory-nested
       magit-read-worktree-directory-offsite
       magit--read-worktree-directory magit--expand-worktree
       magit-worktree-section-map))

(define %repo (string-append (make-temp-file "magit-worktree-test" #t) "/"))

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

(test-begin "schemacs_external_magit_magit_worktree")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)

  (test-equal "the worktree prefix is one unnamed column of two"
    '((#f (group group)))
    (map top-group (transient--get-children 'magit-worktree)))

  (test-equal "the two sub-columns and their keys"
    '(("Create new" ("b" "c")) ("Commands" ("m" "k" "g")))
    (map sub-group
         (vector-ref (car (transient--get-children 'magit-worktree)) 2)))

  (test-equal "the option standard is the sibling reader"
    'magit-read-worktree-directory-sibling
    (let ((f (*magit-read-worktree-directory-function*)))
      (cond ((eq? f magit-read-worktree-directory-sibling)
             'magit-read-worktree-directory-sibling)
            (else f))))

  (test-equal "the offsite base is under XDG_DATA_HOME"
    (expand-file-name "wtrees/" (or (getenv "XDG_DATA_HOME") "~/.local/share"))
    (*magit-read-worktree-offsite-directory*))

  (test-equal "magit--read-worktree-directory uses the prompt"
    '("ANSWER" ("Checkout abc123 in new worktree: " "abc123"))
    (let ((seen #f))
      (parameterize ((*magit-read-worktree-directory-function*
                      (lambda (prompt rev) (set! seen (list prompt rev)) "ANSWER")))
        (list (magit--read-worktree-directory "abc123") seen))))

  (test-equal "a path is passed to git as it stands"
    "/tmp/x y"
    (magit--expand-worktree "/tmp/x y"))

  (test-equal "the section keymap's remaps"
    '(magit-worktree-delete magit-worktree-status)
    (list (lookup-key magit-worktree-section-map (vector 'remap 'magit-delete-thing))
          (lookup-key magit-worktree-section-map (vector 'remap 'magit-visit-thing))))

  (test-assert "every worktree command is registered"
    (and (command-record-named "magit-worktree-checkout")
         (command-record-named "magit-worktree-branch")
         (command-record-named "magit-worktree-move")
         (command-record-named "magit-worktree-delete")
         (command-record-named "magit-worktree-status"))))

(test-end "schemacs_external_magit_magit_worktree")
