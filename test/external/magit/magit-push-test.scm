;; Tests for `(schemacs external magit magit-push)': the prefix's
;; layout and descriptions, the argument reader and the command
;; registrations.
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
 (only (schemacs buffer) allocate-buffer *current-buffer*)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-push)
       magit-push magit-push-arguments))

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

(test-begin "schemacs_external_magit_magit_push")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)

  (test-equal "the push prefix's four groups"
    '(("Arguments" ("-f" "-F" "-h" "-n" "-u" "-T" "-t" "-o"))
      (fn ("p" "u" "e"))
      ("Push" (group group))
      ("Configure" ("C")))
    (map top-group (transient--get-children 'magit-push)))

  (test-equal "the arguments reader is nil outside the transient"
    '()
    (magit-push-arguments))

  (test-assert "every push command is registered"
    (and (command-record-named "magit-push-current")
         (command-record-named "magit-push-current-to-pushremote")
         (command-record-named "magit-push-current-to-upstream")
         (command-record-named "magit-push-other")
         (command-record-named "magit-push-refspecs")
         (command-record-named "magit-push-matching")
         (command-record-named "magit-push-tags")
         (command-record-named "magit-push-tag")
         (command-record-named "magit-push-notes-ref")
         (command-record-named "magit-push-implicitly")
         (command-record-named "magit-push-to-remote"))))

(test-end "schemacs_external_magit_magit_push")
