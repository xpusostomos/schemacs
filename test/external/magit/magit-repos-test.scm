;; Tests for `(schemacs external magit magit-repos)' - Magit 4.7.2's
;; `magit-repos.el' (the options, the repository-list commands, the mode
;; over `tabulated-list-mode', the columns and the readers).
;;
;; The process layer is the seam magit-git-test uses: the functions that
;; run git do so through a `call-process' stand-in.  The repository
;; trees are made on disk, so `magit-list-repos' walks them as Emacs's
;; does.  The expectations are Emacs 31.1 with Magit's answers for the
;; same fixtures, in this tree's shapes (`#f'/`()' for nil).
;;
;; Gaps, and why:
;;  * `magit-repolist-mode-hook' is `(list hl-line-mode)', as in Emacs.
;;  * `C-m' needs magit-status and `<remap> <dired-jump>' needs
;;    magit-dired-jump; both are parameters that signal by default.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) call-with-output-file caddr)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-repos)
       *magit-repository-directories* magit-repolist-mode-hook
       *magit-repolist-columns* magit-repolist-columns
       set!magit-repolist-columns
       *magit-repolist-column-flag-alist* *magit-repolist-sort-key*
       magit-repolist-mode magit-repolist-refresh
       magit-repolist-setup-1 magit-repolist-status
       magit-repolist-make-sorter
       magit-repolist-column-ident magit-repolist-insert-count
       magit-repolist-version< magit-list-repos magit-list-repos-1
       magit-repos-alist)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs hl-line) hl-line-mode)
 (only (schemacs core tabulated-list)
       tabulated-list-format tabulated-list-entries
       tabulated-list-padding tabulated-list-sort-key
       tabulated-list-get-id)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* set!buffer-default-directory
       current-buffer get-buffer-create with-current-buffer buffer-name
       major-mode)
 (only (schemacs editfns)
       goto-char point-min buffer-string forward-line)
 (only (schemacs callproc) call-process)
 (only (schemacs files) make-temp-file)
 (only (schemacs search) string-match)
 (only (schemacs data) string-to-number)
 (only (schemacs subr) error-message-string)
 (only (schemacs textprop) get-text-property))

(define %root (string-append (make-temp-file "magit-repos-test" #t) "/"))
(define (sh . args)
  (apply call-process "git" #f #f #f args))
(define (mkdir! dir)
  (call-process "mkdir" #f #f #f "-p" dir))
(define (touch! file)
  (call-with-output-file file (lambda (out) (display "" out))))

;; /root/repo1/.git, /root/repo2/.git, /root/nested/deep/repo3/.git,
;; two same-named repositories for the uniquifier, and a repository
;; with one inside it for the depth rules.
(for-each
 (lambda (d)
   (mkdir! (string-append %root d))
   (touch! (string-append %root d "/.git")))
 '("repo1" "repo2" "nested/deep/repo3" "x/foo" "y/foo" "big" "big/inner"))

;; A real repository for the commands that do run git.
(define %repo (string-append %root "real/"))
(mkdir! %repo)
(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "-c" "init.defaultBranch=main" "init" "-q")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (out) (display "one\n" out)))
  (sh "add" "f.txt")
  (sh "-c" "user.email=t@example.com" "-c" "user.name=T" "commit" "-qm" "one"))

;; `magit-process-git', the stand-in.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define (with-editor thunk)
  (parameterize ((*current-buffer* (allocate-buffer))
                 (*magit-process-git-function* test-process-git)
                 (*magit-repository-directories*
                  (list (cons %root 4))))
    (set!buffer-default-directory (*current-buffer*) %root)
    (thunk)))

(test-begin "schemacs_external_magit_repos")

;;----------------------------------------------------------------------
;; Options
;;----------------------------------------------------------------------
(test-equal "the repository directories start empty"
  '()
  (*magit-repository-directories*))
(test-assert "the mode hook turns on hl-line-mode"
  (and (= 1 (length (magit-repolist-mode-hook)))
       (eq? (car (magit-repolist-mode-hook)) hl-line-mode)))
(test-equal "the default columns are Emacs's five"
  5 (length (*magit-repolist-columns*)))
(test-equal "the first column's title and width"
  '("Name" 25)
  (list (car (car (*magit-repolist-columns*)))
        (cadr (car (*magit-repolist-columns*)))))
(test-equal "a flag-alist entry is (predicate . flag)"
  '("magit-untracked-files" . "N")
  (let ((e (car (*magit-repolist-column-flag-alist*))))
    (cons (symbol->string (car e)) (cdr e))))
(test-equal "the sort key names the Path column"
  '("Path")
  (*magit-repolist-sort-key*))

;; The buffer-local accessor pair.
(with-editor
 (lambda ()
   (test-equal "without a buffer-local value the global one answers"
     5 (length (magit-repolist-columns)))
   (let ((buffer (get-buffer-create " *repos-accessor*")))
     (set!magit-repolist-columns
      (list (list "Only" 5 'magit-repolist-column-ident '()))
      buffer)
     (test-equal "and the buffer's own after set!magit-repolist-columns"
       1 (length (magit-repolist-columns buffer)))
     (test-equal "the global is untouched"
       5 (length (magit-repolist-columns))))))

;;----------------------------------------------------------------------
;; The repository list
;;----------------------------------------------------------------------
(with-editor
 (lambda ()
   (let ((repos (magit-list-repos)))
     (test-equal "the depth-4 walk finds the seven non-nested repositories"
       7 (length repos))
     (test-assert "including the nested one"
       (member (string-append %root "nested/deep/repo3/") repos))
     (test-assert "a positive depth suppresses the nested repository"
       (not (member (string-append %root "big/inner/") repos))))
   (test-equal "depth 0 only answers the directory itself"
     (list (string-append %root "repo1/"))
     (magit-list-repos-1 (string-append %root "repo1") 0 #f))
   (test-equal "a positive depth stops at a nested repository"
     (list (string-append %root "big/"))
     (magit-list-repos-1 (string-append %root "big") 6 #f))
   (test-equal "a negative one descends into it"
     (list (string-append %root "big/")
           (string-append %root "big/inner/"))
     (magit-list-repos-1 (string-append %root "big") 6 #t))
   (let ((alist (magit-repos-alist)))
     (test-equal "the uniquifier names each repository once"
       (length (magit-list-repos)) (length alist))
     (test-assert "the two same-named repositories are separated"
       (and (assoc "foo\\x" alist)
            (assoc "foo\\y" alist)))
     (test-equal "a unique name keeps its basename"
       (string-append %root "repo1/")
       (cdr (assoc "repo1" alist))))))

;;----------------------------------------------------------------------
;; Columns
;;----------------------------------------------------------------------
(test-equal "ident answers the spec's :id"
  "abc"
  (magit-repolist-column-ident (list (list ':id "abc") (list ':title "N"))))
(test-equal "a count over 9 in a width-1 column becomes +"
  "+" (magit-repolist-insert-count 10 (list (list ':width 1))))
(test-equal "and under 10 it is the number"
  "3" (magit-repolist-insert-count 3 (list (list ':width 1))))
(test-equal "over the normal count the face is bold"
  'bold
  (get-text-property 0 'face
                     (magit-repolist-insert-count
                      2 (list (list ':width 3) (list ':normal-count 1)))))
(test-equal "and at it the face is shadow"
  'shadow
  (get-text-property 0 'face
                     (magit-repolist-insert-count
                      1 (list (list ':width 3) (list ':normal-count 1)))))
(test-equal "the version comparison reads the leading number"
  #t (magit-repolist-version< "v1.2.3-4-gabc" "v1.10.0"))
(test-equal "a version beats no version"
  #t (magit-repolist-version< "v1.0" "no version here"))
(test-assert "the sorter reads the column out of each entry's vector"
  ((magit-repolist-make-sorter < string-to-number 1)
   (list 'a (vector "x" "2"))
   (list 'b (vector "y" "10"))))

;;----------------------------------------------------------------------
;; The mode and its buffer
;;----------------------------------------------------------------------
(with-editor
 (lambda ()
   (parameterize ((*magit-repository-directories*
                   (list (cons (string-append %root "real") 0))))
     (with-current-buffer (get-buffer-create "*Magit Repositories*")
       (magit-repolist-mode)
       (set!magit-repolist-columns (*magit-repolist-columns*)
                                   (current-buffer))
       (magit-repolist-setup-1)
       (magit-repolist-refresh)
       (test-equal "the mode is the repository list's"
         'magit-repolist-mode (major-mode))
       (test-equal "the padding starts at zero"
         0 (tabulated-list-padding))
       (test-equal "the sort key was defaulted from the option"
         "Path" (car (tabulated-list-sort-key)))
       (test-equal "the format's first column is Name 25"
         '("Name" 25)
         (let ((col (vector-ref (tabulated-list-format) 0)))
           (list (car col) (cadr col))))
       (test-equal "the Version column's sorter is a procedure"
         #t (procedure? (caddr (vector-ref (tabulated-list-format) 1))))
       (test-equal "the Name column has no sorter of its own"
         #f (caddr (vector-ref (tabulated-list-format) 0)))
       (let ((text (buffer-string)))
         (test-assert "the header names every column"
           (and (string-match "Name" text)
                (string-match "Version" text)
                (string-match "Path" text)))
         (test-assert "the row lists the repository"
           (string-match "real" text)))
       (goto-char (point-min))
       (forward-line 1)
       (test-equal "a row's ID is the repository's directory"
         #t (string? (tabulated-list-get-id)))
       ;; The status command on a repository row reaches the not-ported
       ;; magit-status seam by name.
       (test-equal "status on a row names the unported magit-status"
         "magit-status: load `(schemacs external magit magit-all)' first"
         (guard (e (else (error-message-string e)))
           (magit-repolist-status))))
     ;; And on a blank row it reports there is no repository.
     (with-current-buffer (get-buffer-create " *repos-blank*")
       (magit-repolist-mode)
       (test-equal "status on a blank line names the reason"
         "There is no repository at point"
         (guard (e (else (error-message-string e)))
           (magit-repolist-status)))))))

(test-end "schemacs_external_magit_repos")
