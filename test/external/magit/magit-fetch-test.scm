;; Tests for `(schemacs external magit magit-fetch)': the two prefixes'
;; layouts, the `:value' of the modules prefix, the argument reader and
;; the command registrations.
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
 (only (schemacs core eieio) oref)
 (only (schemacs transient) transient--get-children transient--init-prefix)
 (only (schemacs external magit magit-fetch)
       magit-fetch magit-fetch-modules magit-fetch-arguments))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (top-group top)
  (list (plist-get (vector-ref top 1) ':description)
        (map child (vector-ref top 2))))

(test-begin "schemacs_external_magit_magit_fetch")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)

  (test-equal "the fetch prefix's four groups"
    '(("Arguments" ("-p" "-t" "-u" "-F"))
      ("Fetch from" ("p" "u" "e" "a"))
      ("Fetch" ("o" "r" "m"))
      ("Configure" ("C")))
    (map top-group (transient--get-children 'magit-fetch)))

  (test-equal "the modules prefix's two groups"
    '(("Arguments" ("-v" "-j"))
      ("Action" ("m")))
    (map top-group (transient--get-children 'magit-fetch-modules)))

  (test-equal "the modules prefix starts with verbose and four jobs"
    '("--verbose" "--jobs=4")
    (oref (transient--init-prefix 'magit-fetch-modules) value))

  (test-equal "the arguments reader is nil outside the transient"
    '()
    (magit-fetch-arguments))

  (test-assert "every fetch command is registered"
    (and (command-record-named "magit-fetch-other")
         (command-record-named "magit-fetch-branch")
         (command-record-named "magit-fetch-refspec")
         (command-record-named "magit-fetch-all")
         (command-record-named "magit-fetch-all-prune")
         (command-record-named "magit-fetch-all-no-prune")
         (command-record-named "magit-fetch-modules"))))

(test-end "schemacs_external_magit_magit_fetch")
