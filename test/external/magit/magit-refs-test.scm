;; Tests for `(schemacs external magit magit-refs)': the options, the
;; mode, the section keymaps, and the five section inserters.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixture repository: `main' with one commit, a
;; `feature' branch with one more, an annotated tag `v2' on feature, a
;; lightweight tag `v1' on main, and a clone with a `local-only'
;; branch. The git-calling paths use the same `call-process' stand-in
;; as `magit-log-test.scm'.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) make-parameter)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* set!buffer-default-directory
       set-buffer-local-value! with-current-buffer current-buffer
       major-mode)
 (only (schemacs frame)
       new-frame *current-frame* *frame-list* *echo-area-buffer*
       frame-selected-window set-window-buffer!)
 (only (schemacs callproc) call-process)
 (only (schemacs files) make-temp-file)
 (only (schemacs editfns) buffer-string)
 (only (schemacs fns) substring-no-properties nth)
  (only (schemacs custom) custom-variable-p)
 (only (schemacs subr) kbd)
 (only (schemacs keymap) lookup-key)
 (only (schemacs textprop) get-text-property)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-get magit-get-mode-buffer)
 (only (schemacs external magit magit-section) magit-root-section)
 (only (schemacs external magit magit-mode) magit-buffer-value)
 (rename (only (schemacs external magit magit-log)
               *magit-refs-show-commit-count* *magit-refs-focus-column-width*)
         (*magit-refs-show-commit-count* %log-show-commit-count)
         (*magit-refs-focus-column-width* %log-focus-column-width))
 (only (schemacs external magit magit-refs)
       ;; options
       *magit-refs-show-commit-count* magit-refs-show-commit-count
       set!magit-refs-show-commit-count
       *magit-refs-pad-commit-counts* *magit-refs-show-remote-prefix*
       *magit-refs-show-branch-descriptions* magit-refs-margin
       *magit-refs-margin-for-tags* *magit-refs-primary-column-width*
       magit-refs-primary-column-width
       *magit-refs-focus-column-width* *magit-refs-filter-alist*
       *magit-visit-ref-behavior* magit-refs-sections-hook
       ;; mode and state
       magit-refs-mode-map magit-refs-mode magit-buffer-refs-args
       set!magit-buffer-refs-args magit-buffer-refs-upstream
       set!magit-buffer-refs-upstream magit-refs-setup-buffer
       magit-refs-refresh-buffer
       ;; commands
       magit-show-refs-arguments magit-read-ref-sort
       ;; sections
       magit-remote-section-map magit-branch-section-map
       magit-tag-section-map magit-insert-branch-description
       magit-insert-tags magit-insert-remote-branches
       magit-insert-local-branches magit-refs--format-local-branches
       magit-refs--format-local-branch magit-refs--format-focus-column
       magit-refs--propertize-branch magit-refs--insert-refname-p
       magit-insert-error-header))

;;------------------------------------------------------------------
;; The fixture repository
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-refs-test" #t) "/"))
(define %base (string-append (make-temp-file "magit-refs-base" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %base)
  (sh "init" "-q" "-b" "main")
  ;; Pin the tag order: `git tag --list -n` honours `tag.sort', and a
  ;; developer's global config would otherwise decide the fixture's order.
  (sh "config" "tag.sort" "refname")
  (call-with-output-file (string-append %base "f.txt")
    (lambda (port) (display "one\n" port)))
  (sh "add" "f.txt")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qm" "first commit")
  (sh "branch" "feature")
  (sh "checkout" "-q" "feature")
  (call-with-output-file (string-append %base "f.txt")
    (lambda (port) (display "two\n" port)))
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qam" "feature commit")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "tag" "-a" "v2" "-m" "tag two")
  (sh "checkout" "-q" "main")
  (sh "tag" "v1"))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "clone" "-q" %base ".")
  (sh "config" "tag.sort" "refname")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (sh "checkout" "-q" "-b" "local-only")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "three\n" port)))
  (sh "commit" "-qam" "local commit")
  (sh "checkout" "-q" "main"))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(test-begin "schemacs_external_magit_magit_refs")

;;------------------------------------------------------------------
;; The options
;;------------------------------------------------------------------
(test-equal "the refs options' defaults"
  (list #f
        (list #f 'age 'magit-log-margin-width #f 18)
        #f #f #f 5 '(16 . 32) '() '())
  (list (magit-refs-show-commit-count)
        (magit-refs-margin)
        (*magit-refs-pad-commit-counts*)
        (*magit-refs-show-remote-prefix*)
        (*magit-refs-show-branch-descriptions*)
        (*magit-refs-focus-column-width*)
        (*magit-refs-primary-column-width*)
        (*magit-refs-filter-alist*)
        (*magit-visit-ref-behavior*)))

(test-equal "the buffer-local options are Custom variables"
  '(#t #t #t #t)
  (list (if (custom-variable-p '*magit-refs-show-commit-count*) #t #f)
        (if (custom-variable-p 'magit-refs-margin) #t #f)
        (if (custom-variable-p '*magit-refs-primary-column-width*) #t #f)
        (if (custom-variable-p '*magit-refs-focus-column-width*) #t #f)))

(test-equal "the sections hook's standard is the five inserters"
  '(magit-insert-error-header magit-insert-branch-description
    magit-insert-local-branches magit-insert-remote-branches
    magit-insert-tags)
  (map (lambda (f) (procedure-name f)) (magit-refs-sections-hook)))

(test-equal "the buffer-local show-commit-count falls back to the option"
  '(#f all all)
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (list (magit-refs-show-commit-count)
            (set!magit-refs-show-commit-count 'all)
            (magit-refs-show-commit-count)))))

;;------------------------------------------------------------------
;; The refname filter
;;------------------------------------------------------------------
(test-equal "the filter alist's boolean decides whether a ref is shown"
  '(#t #t #f)
  (list (parameterize ((*magit-refs-filter-alist* '()))
          (magit-refs--insert-refname-p "refs/heads/main"))
        (parameterize ((*magit-refs-filter-alist*
                        '(("^nomatch" . #f))))
          (magit-refs--insert-refname-p "refs/heads/feature"))
        (parameterize ((*magit-refs-filter-alist*
                        '(("^refs/heads/feat" . #f))))
          (magit-refs--insert-refname-p "refs/heads/feature"))))

(test-equal "a procedure key decides for itself whether the entry matches"
  '(#f #t)
  (list (parameterize ((*magit-refs-filter-alist*
                        (list (cons (lambda (ref)
                                      (equal? ref "refs/heads/feature"))
                                    #f))))
          (magit-refs--insert-refname-p "refs/heads/feature"))
        (parameterize ((*magit-refs-filter-alist*
                        (list (cons (lambda (ref)
                                      (equal? ref "refs/heads/feature"))
                                    #t))))
          ;;; the function returning t makes the entry match, and its
          ;;; value (t) is what the ref is shown by
          (if (magit-refs--insert-refname-p "refs/heads/feature") #t #f))))

;;------------------------------------------------------------------
;; The focus column, the branch faces and the local branches
;;------------------------------------------------------------------
(parameterize ((*current-buffer* %buffer)
               (*magit-process-git-function* test-process-git))
  (set!buffer-default-directory %buffer %repo)

  (test-equal "the focus column marks the upstream and pads to its width"
    '("@ " "@ " "  " "  " "@     " "@     " "    = ")
    (let ((b (allocate-buffer)))
      (with-current-buffer b
        (set!buffer-default-directory b %repo)
        (set!magit-buffer-refs-upstream "HEAD")
        (map (lambda (cfg)
               (parameterize ((*magit-refs-show-commit-count* (nth 0 cfg)))
                 (substring-no-properties
                  (magit-refs--format-focus-column (nth 1 cfg) (nth 2 cfg)))))
             (list (list #f "HEAD" #t)
                   (list #f "main" #t)
                   (list #f "main" #f)
                   (list #f "v1" 'tag)
                   (list #t "HEAD" #t)
                   (list #t "main" #t)
                   (list #t "main" #f))))))

  (test-equal "a reference's face comes from the ref namespace table"
    '(magit-branch-local (magit-branch-local magit-branch-current)
      magit-branch-remote magit-tag)
    (map (lambda (row)
           (get-text-property
            0 'font-lock-face
            (magit-refs--propertize-branch (nth 0 row) (nth 1 row) (nth 2 row))))
         (list (list "main" "refs/heads/main" #f)
               (list "main" "refs/heads/main" 'magit-branch-current)
               (list "origin/main" "refs/remotes/origin/main" #f)
               (list "v1" "refs/tags/v1" #f))))

  (test-equal "the local branches' field lists and the primary column"
    (list 16
          '(("local-only" "  " "local-only" #f #f "      " #f #f #f
             "local commit")
            ("main" "@ " "main" #f #f "            " #f "origin/main " #f
             "first commit")))
    (let ((b (allocate-buffer)))
      (with-current-buffer b
        (set!buffer-default-directory b %repo)
        (set!magit-buffer-refs-upstream "HEAD")
        (set!magit-buffer-refs-args '())
        (let ((lines (magit-refs--format-local-branches)))
          (list (magit-refs-primary-column-width)
                (map (lambda (line)
                       (map (lambda (x)
                              (if (string? x) (substring-no-properties x) x))
                            line))
                     lines)))))))

;;------------------------------------------------------------------
;; The mode, its keymap, and the whole setup path
;;------------------------------------------------------------------
(test-equal "the refs mode map binds the verbosity and margin commands"
  '(magit-refs-set-show-commit-count magit-margin-settings)
  (list (lookup-key magit-refs-mode-map (kbd "C-y"))
        (lookup-key magit-refs-mode-map (kbd "L"))))

(test-equal "the section keymaps' remap bindings"
  '(magit-branch-rename magit-branch-delete magit-visit-ref
    magit-remote-remove)
  (list (lookup-key magit-branch-section-map
                    (kbd "<remap> <magit-file-rename>"))
        (lookup-key magit-branch-section-map
                    (kbd "<remap> <magit-delete-thing>"))
        (lookup-key magit-tag-section-map
                    (kbd "<remap> <magit-visit-thing>"))
        (lookup-key magit-remote-section-map
                    (kbd "<remap> <magit-delete-thing>"))))

(test-equal "the setup buffer holds the mode, the upstream and the args"
  '(magit-refs-mode "HEAD" ("--all") ("HEAD" "--all"))
  (let ((d (make <test-display>))
        (b (allocate-buffer)))
    (parameterize ((current-display d))
      (let ((f (new-frame b 24 80)))
        (parameterize ((*current-frame* f) (*frame-list* (list f))
                       (*current-buffer* b) (*echo-area-buffer* #f)
                       (*magit-process-git-function* test-process-git))
          (set-window-buffer! (frame-selected-window f) b)
          (set!buffer-default-directory b %repo)
          (magit-refs-setup-buffer "HEAD" '("--all"))
          (let ((buf (magit-get-mode-buffer 'magit-refs-mode)))
            (with-current-buffer buf
              (list (major-mode) (magit-buffer-refs-upstream)
                    (magit-buffer-refs-args)
                    (magit-buffer-value)))))))))

(let ((d (make <test-display>))
      (b (allocate-buffer)))
  (parameterize ((current-display d))
    (let ((f (new-frame b 24 80)))
      (parameterize ((*current-frame* f) (*frame-list* (list f))
                     (*current-buffer* b) (*echo-area-buffer* #f)
                     (*magit-process-git-function* test-process-git))
        (set-window-buffer! (frame-selected-window f) b)
        (set!buffer-default-directory b %repo)
        (magit-refs-setup-buffer "HEAD" #f)
        (let ((url (magit-get "remote" "origin" "url"))
              (text (with-current-buffer
                        (magit-get-mode-buffer 'magit-refs-mode)
                      (substring-no-properties (buffer-string)))))
          (test-equal "a refs buffer's text is the five sections, as Emacs draws them"
            (string-append
             "Branches (2)\n"
             "  local-only      local commit\n"
             "@ main            origin/main first commit\n"
             "\n"
             "Remote origin (" url ") (2)\n"
             "  feature         feature commit\n"
             "  main            first commit\n"
             "\n"
             "Tags (2)\n"
             "  v1              first commit\n"
             "  v2              tag two\n"
             "\n")
            text))))))

(test-assert "one binding for the two refs options (re-exported from magit-log)"
  (and (eq? *magit-refs-show-commit-count* %log-show-commit-count)
       (eq? *magit-refs-focus-column-width* %log-focus-column-width)))

(parameterize ((*magit-refs-show-commit-count* 'all)
               (*magit-refs-focus-column-width* 7))
  (test-equal "and a change through one is seen through the other"
    '(all 7)
    (list (%log-show-commit-count) (%log-focus-column-width))))

(test-end "schemacs_external_magit_magit_refs")
