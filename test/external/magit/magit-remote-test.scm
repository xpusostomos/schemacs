;; Tests for `(schemacs external magit magit-remote)': the options, the
;; two prefixes' layouts, the transfer utilities, and the remote
;; commands against real repositories.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;; The git-calling paths use the same `call-process' stand-in as
;; `magit-git-test.scm'; a test display and frame are bound because
;; the rename, add and prune commands end in `magit-refresh'.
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
 (only (schemacs fns) substring-no-properties plist-get)
 (only (schemacs subr) string-trim-right)
 (only (schemacs textprop) get-text-property)
 (only (schemacs transient) transient--get-children)
 (only (schemacs custom) custom-variable-p)
 (only (schemacs external magit magit-base) magit-no-confirm)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-git-lines magit-git-string)
 (only (schemacs external magit magit-remote)
       *magit-remote-add-set-remote.pushDefault*
       *magit-remote-direct-configure* *magit-prefer-push-default*
       magit-remote magit-read-url magit-remote-add magit-remote-rename
       magit-remote-remove magit-remote--cleanup-push-variables
       magit--refspec-re magit-remote-prune magit-remote-prune-refspecs
       magit-remote-set-head magit-remote-unset-head
       magit-update-default-branch magit-remote-unshallow
       *magit-git-fetch-function* magit-remote-configure
       magit--read-remote-scope magit-remote.<remote>.url
       magit-remote.<remote>.fetch magit-remote.<remote>.pushurl
       magit-remote.<remote>.push magit-remote.<remote>.tagopt
       magit-remote.<remote>.followremotehead
       magit--push-remote-variable magit--select-push-remote))

;;------------------------------------------------------------------
;; Fixture A: a repository with `origin' (a bare base), `main' pushed
;; and tracking, and both push variables set.
;;------------------------------------------------------------------

(define %base (string-append (make-temp-file "magit-remote-base" #t) "/"))
(define %repo (string-append (make-temp-file "magit-remote-test" #t) "/"))
(define %repo2 (string-append (make-temp-file "magit-remote-prune" #t) "/"))
(define %base2 (string-append (make-temp-file "magit-remote-base2" #t) "/"))

(define (sh cd . args)
  (apply call-process "git" #f #f #f "-C" cd args))

(define (write-file! dir name text)
  (call-with-output-file (string-append dir name)
    (lambda (port) (display text port))))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %base)
  (sh "/tmp" "init" "-q" "--bare" %base)
  (sh %repo "init" "-q" "-b" "main")
  (sh %repo "config" "user.email" "test@example.com")
  (sh %repo "config" "user.name" "Test")
  (write-file! %repo "f.txt" "one\n")
  (sh %repo "add" "f.txt")
  (sh %repo "commit" "-qm" "one")
  (sh %repo "remote" "add" "origin" (string-trim-right %base "/"))
  (sh %repo "push" "-q" "origin" "main")
  (sh %repo "config" "branch.main.remote" "origin")
  (sh %repo "config" "branch.main.merge" "refs/heads/main")
  (sh %repo "config" "branch.main.pushRemote" "origin")
  (sh %repo "config" "remote.pushDefault" "origin")
  (sh %repo "remote" "set-head" "origin" "main"))

;;------------------------------------------------------------------
;; Fixture B: a stale branch refspec - `refs/heads/old/*' no longer
;; exists on the remote, but its tracking refs do.
;;------------------------------------------------------------------

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %base2)
  (sh "/tmp" "init" "-q" "--bare" %base2)
  (sh %repo2 "init" "-q" "-b" "main")
  (sh %repo2 "config" "user.email" "test@example.com")
  (sh %repo2 "config" "user.name" "Test")
  (write-file! %repo2 "f.txt" "one\n")
  (sh %repo2 "add" "f.txt")
  (sh %repo2 "commit" "-qm" "one")
  (sh %repo2 "remote" "add" "origin" (string-trim-right %base2 "/"))
  (sh %repo2 "push" "-q" "origin" "main")
  (sh %repo2 "checkout" "-qb" "old/x")
  (write-file! %repo2 "g.txt" "old\n")
  (sh %repo2 "add" "g.txt")
  (sh %repo2 "commit" "-qm" "old x")
  (sh %repo2 "push" "-q" "origin" "old/x")
  (sh %repo2 "checkout" "-q" "main")
  (sh %repo2 "config" "branch.main.remote" "origin")
  (sh %repo2 "config" "branch.main.merge" "refs/heads/main")
  (sh %repo2 "config" "--add" "remote.origin.fetch"
      "+refs/heads/old/*:refs/remotes/origin/old/*")
  (sh %repo2 "fetch" "-q" "origin")
  (sh %base2 "branch" "-D" "old/x"))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(define (norm-group g)
  (list (plist-get (vector-ref g 1) ':description)
        (map (lambda (c)
               (cond ((vector? c) (norm-group c))
                     ((pair? c)
                      (list (plist-get (cdr c) ':key)
                            (plist-get (cdr c) ':description)))
                     (else c)))
             (vector-ref g 2))))

(test-begin "schemacs_external_magit_magit_remote")

;;------------------------------------------------------------------
;; The pure parts
;;------------------------------------------------------------------
(test-equal "the remote options' defaults"
  '(ask-if-unset #t #f)
  (list (*magit-remote-add-set-remote.pushDefault*)
        (*magit-remote-direct-configure*)
        (*magit-prefer-push-default*)))

(test-equal "the option names are Custom variables, as Emacs's are"
  '(#t #t #t)
  (list (if (custom-variable-p '*magit-remote-add-set-remote.pushDefault*) #t #f)
        (if (custom-variable-p '*magit-remote-direct-configure*) #t #f)
        (if (custom-variable-p '*magit-prefer-push-default*) #t #f)))

(test-equal "the push remote variable names, per branch and preference"
  '(("branch.main.pushRemote" "pushRemote") "remote.pushDefault" "pushDefault")
  (list (let ((*magit-prefer-push-default* #f))
          (list (substring-no-properties (magit--push-remote-variable "main"))
                (substring-no-properties (magit--push-remote-variable "main" #t))))
        (parameterize ((*magit-prefer-push-default* #t))
          (substring-no-properties (magit--push-remote-variable "main")))
        (parameterize ((*magit-prefer-push-default* #t))
          (substring-no-properties (magit--push-remote-variable "main" #t)))))

(test-equal "the push remote variable is propertized bold"
  'bold
  (get-text-property 0 'face (magit--push-remote-variable "main")))

(test-equal "the prefix's groups, keys and labels, as Emacs lays them out"
  '(("Variables" (("u" #f) ("U" #f) ("s" #f) ("S" #f) ("O" #f) ("h" #f)))
    ("Arguments for add" (("-f" "Fetch after add")))
    ("Actions" ((#f (("a" "Add") ("r" "Rename") ("k" "Remove")))
                (#f (("C" "Configure...")
                     ("p" "Prune stale branches")
                     ("P" "Prune stale refspecs")
                     ("z" "Unshallow remote")))
                (#f (("d u" #f))))))
  ;; The C lists the three groups at the top level (no enclosing
  ;; columns vector), so the layout is a list of group vectors.
  (map norm-group (transient--get-children 'magit-remote)))

;;------------------------------------------------------------------
;; The commands, on fixture A
;;------------------------------------------------------------------
(parameterize ((current-display (make <test-display>)))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    (test-equal "renaming a remote moves both push variables"
      '(("upstream") "upstream" "upstream")
      (begin
        (magit-remote-rename "origin" "upstream")
        (list (magit-git-lines "remote")
              (magit-git-string "config" "remote.pushDefault")
              (magit-git-string "config" "branch.main.pushRemote"))))

    (test-equal "set-head names the remote's default branch, unset-head removes it"
      '("refs/remotes/upstream/main" #f)
      (begin
        (magit-remote-set-head "upstream")
        (let ((head (magit-git-string "symbolic-ref"
                                      "refs/remotes/upstream/HEAD")))
          (magit-remote-unset-head "upstream")
          (list head
                (magit-git-string "symbolic-ref"
                                  "refs/remotes/upstream/HEAD")))))

    (test-equal "adding a remote with a string setting also sets pushDefault"
      '(("second" "upstream") "second")
      (parameterize ((*magit-remote-add-set-remote.pushDefault* "second"))
        (magit-remote-add "second" (string-trim-right %base "/") #f)
        (list (magit-git-lines "remote")
              (magit-git-string "config" "remote.pushDefault"))))

    (test-equal "removing a remote clears the push variables that named it"
      '(("second") "second" #f)
      (begin
        (magit-remote-remove "upstream")
        (list (magit-git-lines "remote")
              (magit-git-string "config" "remote.pushDefault")
              (magit-git-string "config" "branch.main.pushRemote")))))

  ;;----------------------------------------------------------------
  ;; The refspec prune, on fixture B
  ;;----------------------------------------------------------------
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo2)

    (test-equal "a stale refspec's config and tracking refs are pruned"
      ;; Fixture B never runs `remote set-head', so there is no
      ;; `origin/HEAD' symbolic ref to list.
      (list '("+refs/heads/*:refs/remotes/origin/*")
            '("origin/main"))
      (begin
        (parameterize ((magit-no-confirm '(prune-stale-refspecs)))
          (magit-remote-prune-refspecs "origin"))
        (list (magit-git-lines "config" "--get-all" "remote.origin.fetch")
              (magit-git-lines "for-each-ref" "--format=%(refname:short)"
                               "refs/remotes/origin"))))))

(test-end "schemacs_external_magit_magit_remote")
