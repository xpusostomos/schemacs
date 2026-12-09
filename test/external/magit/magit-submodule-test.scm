;; Tests for `(schemacs external magit magit-submodule)': the prefix's
;; layout, the two path/name readers, the list columns and the two
;; worktree helpers.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixtures, through the `call-process' stand-in
;; `magit-git-test.scm' uses.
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
 (only (schemacs files) make-temp-file make-directory y-or-n-p
       file-relative-name insert-file-contents)
 (only (schemacs fileio) expand-file-name file-exists-p)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs editfns) buffer-string)
 (only (schemacs subr) with-temp-buffer)
 (only (schemacs transient) transient--get-children)
 (only (schemacs keymap) lookup-key)
 (only (schemacs character) kbd)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs external magit magit-submodule)
       magit-submodule magit-submodule-read-path
       magit-submodule-read-name-for-path
       magit-submodule-list-module-populated-p magit-modulelist-column-path
       *magit-submodule-list-columns* *magit-submodule-list-sort-key*
       magit-submodule--restore-worktree magit-modules-section-map
       magit-module-section-map))

;;------------------------------------------------------------------
;; The fixture repository: a .gitmodules entry and a populated module.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-submodule-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (call-with-output-file (string-append %repo ".gitmodules")
    (lambda (port)
      (display "[submodule \"mods/inner\"]\n\tpath = mods/inner\n\turl = https://example.com/x\n" port)))
  (make-directory (string-append %repo "pop/.git") #t))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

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

(test-begin "schemacs_external_magit_magit_submodule")

(parameterize ((current-display %test-display))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; The prefix
    ;;--------------------------------------------------------------
    (test-equal "the submodule prefix's groups"
      '(("Arguments" ("-f" "-r" "-N" "-C" "-R" "-M" "-U"))
        ("One module actions" ("a" "r" "p" "u" "s" "d" "k"))
        ("Populated modules actions" ("l" "f")))
      (map (lambda (g) (list (description g)
                             (map child (vector-ref g 2))))
           (transient--get-children 'magit-submodule)))

    ;;--------------------------------------------------------------
    ;; The readers
    ;;--------------------------------------------------------------
    (test-equal "the path reader's default is the url's basename"
      "foo"
      (let ((script (test-display-script %test-display)))
        (set!test-display-script %test-display (list 13))
        (let ((answer (magit-submodule-read-path
                       "Add submodules at path: "
                       "https://example.com/foo.git")))
          (set!test-display-script %test-display script)
          answer)))

    (test-equal "the name reader's default comes from .gitmodules"
      "mods/inner"
      (let ((script (test-display-script %test-display)))
        (set!test-display-script %test-display (list 13))
        (let ((answer (magit-submodule-read-name-for-path "mods/inner")))
          (set!test-display-script %test-display script)
          answer)))

    (test-equal "the name reader's short form is the same for a nested path"
      "mods/inner"
      (let ((script (test-display-script %test-display)))
        (set!test-display-script %test-display (list 13))
        (let ((answer (magit-submodule-read-name-for-path "mods/inner" #t)))
          (set!test-display-script %test-display script)
          answer)))

    ;;--------------------------------------------------------------
    ;; The list
    ;;--------------------------------------------------------------
    (test-equal "the populated predicate"
      '(#t #f)
      (list (magit-submodule-list-module-populated-p "pop")
            (magit-submodule-list-module-populated-p "nothere")))

    (test-equal "the columns' names, in Emacs's order"
      '("Path" "Version" "Branch" "B<P" "B<U" "B>P" "B>U" "S" "B")
      (map car (*magit-submodule-list-columns*)))

    (test-equal "the default sort key is Path"
      "Path"
      (car (*magit-submodule-list-sort-key*)))

    (test-equal "the path column inserts the module's path"
      "mods/inner"
      (magit-modulelist-column-path (list (list ':path "mods/inner"))))

    ;;--------------------------------------------------------------
    ;; Restoring a worktree from an existing gitdir
    ;;--------------------------------------------------------------
    (let* ((gitdir (string-append %repo "gitdir"))
           (worktree (string-append %repo "wt")))
      (sh "init" "-q" "-b" "main" gitdir)
      (call-with-output-file (string-append gitdir "/f")
        (lambda (port) (display "x\n" port)))
      (parameterize ((*current-buffer* (allocate-buffer)))
        (set!buffer-default-directory (*current-buffer*) gitdir)
        (sh "add" "f")
        (sh "commit" "-qm" "one"))
      ;; Emacs's own run of this helper on a `git init` gitdir (no
      ;; `commondir`) signals `magit-outside-git-repo` from the reset;
      ;; ours runs the reset too and it fails the same way.
      (guard (e (else #f))
        (magit-submodule--restore-worktree worktree gitdir))
      (test-equal "the worktree's .git file names the gitdir"
        (string-append "gitdir: " (file-relative-name gitdir worktree) "\n")
        (with-temp-buffer
          (insert-file-contents (string-append worktree "/.git"))
          (buffer-string)))
      (test-equal "no file is checked out when the gitdir is not a real worktree gitdir"
        #f
        (file-exists-p (string-append worktree "/f"))))

    ;;--------------------------------------------------------------
    ;; The section keymaps
    ;;--------------------------------------------------------------
    (test-assert "the module section map's visit key"
      (and (lookup-key magit-module-section-map (kbd "C-j")) #t))
    (test-assert "the modules section map's visit key"
      (and (lookup-key magit-modules-section-map (kbd "<remap> <magit-visit-thing>"))
           #t))))

(test-end "schemacs_external_magit_magit_submodule")
