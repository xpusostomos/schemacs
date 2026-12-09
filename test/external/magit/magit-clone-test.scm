;; Tests for `(schemacs external magit magit-clone)': the prefix's
;; layout, the url/name converters and the command registrations.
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
 (only (schemacs external magit magit-git) magit-set)
 (only (schemacs external magit magit-clone)
       magit-clone magit-clone--url-to-name magit-clone--name-to-url
       magit-clone--format-url *magit-clone-name-alist*))

(define %repo (string-append (make-temp-file "magit-clone-test" #t) "/"))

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

(define (top-group top)
  (list (plist-get (vector-ref top 1) ':description)
        (map child (vector-ref top 2))))

(test-begin "schemacs_external_magit_magit_clone")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)

  (test-equal "the clone prefix's four groups"
    '(("Fetch arguments" ("-B" "-n" "-S" "-l"))
      ("Setup arguments" ("-o" "-b" #f "-g" "-t"))
      ("Local sharing arguments" ("-s" "-h"))
      ("Clone" ("C" "s" "d" "e" ">" "b" "m")))
    (map top-group (transient--get-children 'magit-clone)))

  (test-equal "a url's last component is its name"
    '("repo" "repo" "myrepo")
    (list (magit-clone--url-to-name "https://github.com/u/repo.git")
          (magit-clone--url-to-name "git@github.com:u/repo")
          (magit-clone--url-to-name "/tmp/x/myrepo")))

  (test-equal "the default url format wraps the name in git@host:name.git"
    "git@github.com:u/repo.git"
    (magit-clone--format-url "github.com" "github.user" "u/repo"))

  (test-equal "sourcehut uses its own format"
    "git@git.sr.ht:u/r"
    (magit-clone--format-url "git.sr.ht" "sourcehut.user" "u/r"))

  (test-equal "an ownerless name takes the git variable"
    "git@gitlab.com:myuser/repo.git"
    (begin
      (magit-set "myuser" "gl.user")
      (magit-clone--format-url "gitlab.com" "gl.user" "repo")))

  (test-equal "a gh: prefix is the github name"
    "git@github.com:a/b.git"
    (magit-clone--name-to-url "gh:a/b"))

  (test-assert "an unknown name with no user variable signals"
    (guard (e (#t #t))
      (magit-clone--name-to-url "unknownrepo")
      #f))

  (test-assert "every clone command is registered"
    (and (command-record-named "magit-clone-regular")
         (command-record-named "magit-clone-shallow")
         (command-record-named "magit-clone-shallow-since")
         (command-record-named "magit-clone-shallow-exclude")
         (command-record-named "magit-clone-bare")
         (command-record-named "magit-clone-mirror")
         (command-record-named "magit-clone-sparse"))))

(test-end "schemacs_external_magit_magit_clone")
