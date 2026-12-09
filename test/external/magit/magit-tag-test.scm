;; Tests for `(schemacs external magit magit-tag)': the prefix's
;; layout, the release regexps and `magit--list-releases' against a
;; repository with release and non-release tags.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixture, through the `call-process' stand-in
;; `magit-git-test.scm' uses.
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
 (only (schemacs search) string-match)
 (rename (only (schemacs search) match-string-no-properties)
         (match-string-no-properties match-str))
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-list-tags)
 (only (schemacs external magit magit-tag)
       magit-tag magit-tag-arguments magit-tag:--local-user
       magit-tag-version-regexp-alist magit-release-tag-regexp
       magit-release-commit-regexp magit--list-releases))

;;------------------------------------------------------------------
;; The fixture repository: one commit and three tags.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-tag-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  ;; A developer's global `tag.sort' would otherwise decide the order.
  (sh "config" "tag.sort" "refname")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "x\n" port)))
  (sh "add" "f.txt")
  (sh "commit" "-qm" "one")
  (sh "tag" "v1.0.0")
  (sh "tag" "-a" "v1.1.0" "-m" "Release 1.1.0")
  (sh "tag" "not-a-release"))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (description v)
  (let ((d (plist-get (vector-ref v 1) ':description)))
    (cond ((string? d) d)
          ((procedure? d) 'fn)
          ((not d) #f)
          (else d))))

(test-begin "schemacs_external_magit_magit_tag")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f)
               (*magit-process-git-function* test-process-git))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)

  ;;--------------------------------------------------------------
  ;; The prefix
  ;;--------------------------------------------------------------
  (test-equal "the tag prefix's two groups"
    ;; Emacs's argument child carries no `:key' (its spec is
    ;; `(transient-suffix :command magit-tag:--local-user)').
    '(("Arguments" ("-f" "-e" "-a" "-s" #f))
      ("Create" ("t" "r"))
      ("Do" ("k" "p")))
    (let ((kids (transient--get-children 'magit-tag)))
      (cons (list (description (car kids))
                  (map child (vector-ref (car kids) 2)))
            (map (lambda (g)
                   (list (description g) (map child (vector-ref g 2))))
                 (vector-ref (cadr kids) 2)))))

  (test-assert "magit-tag is a command"
    (and (command-record-named "magit-tag") #t))

  (test-equal "no transient is set up outside a prefix"
    '()
    (magit-tag-arguments))

  ;;--------------------------------------------------------------
  ;; The release regexps and list
  ;;--------------------------------------------------------------
  (test-equal "the release tag regexp's two groups"
    '("v" "1.1.0")
    (list (begin (string-match magit-release-tag-regexp "v1.1.0")
                 (match-str 1 "v1.1.0"))
          (match-str 2 "v1.1.0")))

  (test-equal "a bare version has no prefix group"
    '(#f "2.0.0")
    (list (begin (string-match magit-release-tag-regexp "2.0.0")
                 (match-str 1 "2.0.0"))
          (match-str 2 "2.0.0")))

  (test-equal "the release commit regexp captures the version"
    "1.1.0"
    (begin (string-match magit-release-commit-regexp
                         "Release version 1.1.0")
           (match-str 1 "Release version 1.1.0")))

  (test-equal "the version regexp alist is Emacs's"
    '(-4 -4 -4 -4 -3 -2 -1)
    (map cdr magit-tag-version-regexp-alist))

  (test-equal "releases are listed highest first, non-releases skipped"
    '(("1.1.0" "v1.1.0" "Release 1.1.0") ("1.0.0" "v1.0.0" "one"))
    (magit--list-releases))

  (test-equal "every tag is listed, in git's own order"
    '("not-a-release" "v1.0.0" "v1.1.0")
    (magit-list-tags)))

(test-end "schemacs_external_magit_magit_tag")
