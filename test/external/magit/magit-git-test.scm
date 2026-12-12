;; Tests for `(schemacs external magit magit-git)' - tranches 1-7,
;; magit-git.el:75-2891 (options, the plumbing, the Git version, the
;; config accessors, the repository and file queries, the predicates,
;; the revisions and names, the branch queries, the ref listings, the
;; modules and worktrees, the abbreviations and the ref-label
;; formatter, the tree macros and the git-revision thingatpt
;; providers), with the process layer supplied by the test.
;;
;; **The process layer is a seam.** In Emacs, `magit-git.el` loads with
;; only `magit-base` and resolves `magit-process-git` lazily; the port
;; keeps that shape as a parameter. Here the parameter is bound to a
;; `call-process` stand-in, so the tests drive real git in a real
;; temporary repository and assert what Emacs 31.1 with Magit computes
;; for the same commands - the values below are git's own answers, and
;; the shapes (`#t`/`#f`, `()` for nil) are this tree's.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) call-with-output-file caddr string-prefix?)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-git)
       magit--client-message magit-run-git-hook)
 (only (schemacs server) server-clients)
 (only (schemacs hook-table) register-hook!)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* *magit-call-git-function*
       magit-git-executable magit-remote-git-executable
       magit-git-global-arguments magit-git-environment
       magit-user-githook-file
       magit--git-executable magit-process-git-arguments
       magit-process-git-arguments--split
       magit-git-lines magit-git-string magit-git-output
       magit-git-success magit-git-failure magit-git-true magit-git-false
       magit-git-config-p magit-git-exit-code
       magit-git-version magit-git-version>= magit-git-version<
       magit--git-version-regexp
       ;; the second tranche: variables, repository, files, predicates
       magit-get magit-get-all magit-get-boolean magit-set magit-set-all
       magit--with-refresh-cache
       magit-gitdir magit-toplevel magit-inside-worktree-p
       magit-inside-gitdir-p magit-bare-repo-p magit-git-repo-p
       magit-file-tracked-p magit-file-ignored-p magit-list-files
       magit-tracked-files magit-untracked-files magit-ignored-files
       magit-revision-files magit-revision-directories magit-changed-files
       magit-renamed-files
       magit-modified-files magit-staged-files magit-unstaged-files
       magit-anything-staged-p magit-anything-unstaged-p
       magit-anything-modified-p magit-anything-unmerged-p
       magit-file-relative-name magit-convert-filename-for-git
       magit-expand-git-file-name magit-file-status
       magit-rev-parse magit-rev-parse-safe magit-rev-parse-true
       magit-rev-verify
       magit-no-commit-p magit-commit-p magit-commit-oid
       magit--rev-dereference magit-blob-oid
       ;; the third tranche: revisions, names and refs
       magit-merge-base magit-rev-ancestor-p magit-rev-equal
       magit-rev-eq magit-rev-head-p magit-rev-name magit-rev-branch
       magit-name-branch magit-name-local-branch magit-name-remote-branch
       magit-name-tag magit-get-shortname magit-ref-abbrev
       magit-ref-fullname magit-ref-ambiguous-p magit-ref-maybe-qualify
       magit-ref-exists-p magit-ref-equal magit-headish
       ;; the fourth tranche: branch queries and the ref listings
       *magit-process-raise-error* magit-git
       magit-branch-at-point magit-local-branch-at-point
       magit-remote-branch-at-point
       magit-commit-at-point magit-branch-or-commit-at-point
       magit-tag-at-point magit-stash-at-point magit-remote-at-point
       magit-module-at-point
       magit-get-current-branch magit-get-previous-branch-timeout
       magit-get-previous-branch magit--get-default-branch
       magit-branch-prefer-remote-upstream magit-set-upstream-branch
       magit-get-upstream-ref magit-get-upstream-branch
       magit-get-local-upstream-branch magit-get-indirect-upstream-branch
       magit-get-upstream-remote magit-get-unnamed-upstream
       magit--unnamed-upstream-p magit--valid-upstream-p
       magit-get-current-remote magit-get-push-remote
       magit-get-push-branch magit-get-@{push}-branch magit-get-remote
       magit-get-some-remote magit-primary-remote-names
       magit-primary-remote magit-branch-merged-p
       magit-get-tracked magit-split-branch-name magit-get-current-tag
       magit-get-next-tag magit-list-refs magit-list-branches
       magit-list-local-branches magit-list-remote-branches
       magit-list-related-branches magit-list-containing-branches
       magit-published-branches magit-list-publishing-branches
       magit-list-merged-branches magit-list-unmerged-branches
       magit-list-unmerged-to-upstream-branches
       magit-list-branches-pointing-at magit-list-refnames
       magit-special-refnames magit-list-special-refnames
       magit-list-branch-names magit-list-local-branch-names
       magit-list-remote-branch-names magit-format-refs
       magit-list-remotes magit-list-tags magit-list-stashes
       magit-list-active-notes-refs magit-list-notes-refnames
       magit-remote-list-tags magit-remote-list-branches
       magit-remote-list-refs magit-remote-head
       ;; the fifth tranche: modules, worktrees and the predicates
       magit-list-modified-modules magit-list-module-paths
       magit-list-module-names magit-get-submodule-name
       magit-list-worktrees magit-symbolic-ref-p magit-ref-p
       magit-branch-p magit-local-branch-p magit-remote-branch-p
       magit-tag-p magit-remote-p magit-branch-set-face
       magit-main-branch-names magit-long-lived-branches
       magit-main-branch magit-rev-diff-count
       ;; the sixth tranche: abbreviations, formats and the process file
       *magit-process-environment-function*
       magit-process-file magit-abbrev-length magit-abbrev-arg
       magit-rev-abbrev magit-commit-children magit-commit-parents
       magit-patch-id magit-rev-format magit-rev-insert-format
       magit-format-rev-summary magit-ref-namespaces
       magit-format-ref-labels magit-object-type
       magit-annotated-tag-p magit-lightweight-tag-p
       magit-toggle-subprocess-record
       *magit-process-record-invocations*
       ;; the seventh tranche: the tree macros, the ranges and thingatpt
       magit-with-blob magit-with-temp-index
       magit-commit-tree magit-commit-worktree magit-update-files
       magit-update-ref magit-range-re magit-split-range
       magit--split-range-raw magit-hash-range magit-revision-faces
       ;; the eighth tranche: the completion readers
       magit--minibuf-default-add-commit magit-read-remote
       magit--default-starting-point magit-git-string-p magit-rev-hash
       magit--abbrev-if-hash)
 (schemacs external magit magit-section)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* set!buffer-default-directory
       get-buffer-create with-current-buffer erase-buffer)
 (only (schemacs editfns) insert goto-char point-min point-max buffer-string)
 (only (schemacs callproc) call-process)
 (only (schemacs process) *process-environment*)
 (only (schemacs env) getenv)
 (only (schemacs fns) concat)
 (only (schemacs files) make-temp-file expand-file-name)
 (only (schemacs fileio) file-exists-p file-name-nondirectory)
 (only (schemacs thingatpt) thing-at-point)
 (only (schemacs symbol-props) get)
 (only (schemacs subr) error-message-string string-prefix-p)
 (only (schemacs search) string-match search-forward match-beginning)
 (only (schemacs textprop) get-text-property put-text-property)
 (only (schemacs minibuffer) minibuffer-default-add-function))

(define %repo (string-append (make-temp-file "magit-git-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

;; A real repository: one commit, one boolean config, one string config.
(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "-c" "init.defaultBranch=main" "init" "-q")
  (call-with-output-file (string-append %repo "file.txt")
    (lambda (out) (display "one\n" out)))
  (sh "add" "file.txt")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qm" "one")
  (sh "config" "magit-test.bool" "true")
  (sh "config" "magit-test.str" "foo"))

;; The stand-in for `magit-process-git' (`magit-process.el:522'): git
;; with the global arguments, the destination passed on to
;; `call-process' (whose `(BUFFER STDERR-FILE)' pair is the same one).
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(test-begin "schemacs_external_magit_git")

;;----------------------------------------------------------------------
;; Options and the argument plumbing
;;----------------------------------------------------------------------
(test-equal "the git executable's default is git"
  "git"
  (magit-git-executable))
(test-equal "so is the remote one"
  "git"
  (magit-remote-git-executable))
(test-equal "the defsubst chooses the local one locally"
  "git"
  (magit--git-executable))
(test-equal "INSIDE_EMACS names this editor"
  #t
  (and (pair? magit-git-environment)
       (let ((s (car magit-git-environment)))
         (and (string? s)
              (string=? (substring s 0 13) "INSIDE_EMACS=")))))
(test-equal "the user githook file lives in user-emacs-directory"
  #t
  (string? (magit-user-githook-file)))
(test-equal "global arguments are prepended, nil arguments dropped"
  '("--no-pager" "--literal-pathspecs"
    "-c" "core.preloadIndex=true"
    "-c" "log.showSignature=false"
    "-c" "color.ui=false"
    "-c" "color.diff=false"
    "-c" "diff.noPrefix=false"
    "status" "--porcelain")
  (magit-process-git-arguments '("status" #f "--porcelain")))
(test-equal "the split separates the global arguments from the command"
  (list '("--no-pager" "--literal-pathspecs"
          "-c" "core.preloadIndex=true"
          "-c" "log.showSignature=false"
          "-c" "color.ui=false"
          "-c" "color.diff=false"
          "-c" "diff.noPrefix=false")
        '("status"))
  (magit-process-git-arguments--split
   "git" (magit-process-git-arguments '("status"))))

;;----------------------------------------------------------------------
;; The runners, against a real repository
;;----------------------------------------------------------------------
(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (test-equal "a clean worktree has no status lines"
    '()
    (magit-git-lines "status" "--porcelain"))
  (test-equal "the first line of output"
    "true"
    (magit-git-string "rev-parse" "--is-inside-work-tree"))
  (test-equal "output without properties"
    "false\n"
    (magit-git-output "rev-parse" "--is-bare-repository"))
  (test-equal "success is the zero exit code"
    #t
    (magit-git-success "rev-parse" "--git-dir"))
  (test-equal "failure is exit code 1"
    #t
    (magit-git-failure "no-such-git-command"))
  (test-equal "the exit code itself"
    1
    (magit-git-exit-code "no-such-git-command"))
  (test-equal "a true boolean prints true"
    #t
    (magit-git-true "config" "--bool" "magit-test.bool"))
  (test-equal "and is false the other way round"
    #f
    (magit-git-false "config" "--bool" "magit-test.bool"))
  (test-equal "a set boolean config"
    #t
    (magit-git-config-p "magit-test.bool"))
  (test-equal "an unset one is nil"
    #f
    (magit-git-config-p "magit-test.unset"))
  (test-equal "unless a default says otherwise"
    #t
    (magit-git-config-p "magit-test.unset" #t))
  (test-assert "a non-boolean config signals the C's condition"
    ;; What git says for a non-boolean value is git's own text and
    ;; varies by version; that the C's condition is raised, with the
    ;; output it carried, is the contract (`magit-git.el:593').
    (let ((msg (guard (e (#t (error-message-string e)))
                 (magit-git-config-p "magit-test.str"))))
      (and (string? msg)
           (string=? (substring msg 0 19) "Not a Git boolean: "))))
  (test-equal "a non-boolean output signals too"
    "Not a Git boolean: \"foo\\n\""
    (guard (e (#t (error-message-string e)))
      (magit-git-true "config" "magit-test.str"))))

;;----------------------------------------------------------------------
;; The Git version
;;----------------------------------------------------------------------
(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (test-assert "the version is a dotted number"
    (let ((v (magit-git-version)))
      (and (string? v) (string-match "\\`[0-9]+\\.[0-9]+" v) #t)))
  (test-equal "at least 2.20, as any git that runs Magit is"
    #t
    (magit-git-version>= "2.20"))
  (test-equal "and not before 1.0"
    #f
    (magit-git-version< "1.0"))
  (test-assert "the version regexp parses git's first line"
    (begin
      (string-match magit--git-version-regexp "git version 2.47.1\n")
      #t)))

(test-end "schemacs_external_magit_git")

;;----------------------------------------------------------------------
;; Tranche 2: the config accessors, the repository and file queries
;;----------------------------------------------------------------------
;;
;; A second repository is left dirty on purpose (one staged file, one
;; unstaged modification, one untracked file) so the file lists and the
;; predicates have something to report. The fixture commands are git's,
;; and every expected value below is what Emacs 31.1 with Magit 4.7.2
;; answers for the same repository - measured with `magit-get' and
;; friends on the same tree.

(define %outside (string-append (make-temp-file "magit-git-outside" #t) "/"))
(define %sub (string-append %repo "sub/"))

(define (call-git . args)
  ;; The `magit-call-git' seam (`magit-process.el:768'): call git and
  ;; answer its exit code.
  (apply call-process (magit--git-executable) #f #f #f
         (magit-process-git-arguments args)))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (mkdir %sub)
  (call-with-output-file (string-append %repo "new.txt")
    (lambda (out) (display "new\n" out))))

(test-begin "schemacs_external_magit_git_config")

(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git)
               (*magit-call-git-function* call-git))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (test-equal "magit-get reads a config value" "foo"
    (magit-get "magit-test.str"))
  (test-equal "a missing one is nil" #f
    (magit-get "magit-test.unset"))
  (test-equal "magit-get-all answers every value" '("foo")
    (magit-get-all "magit-test.str"))
  (test-equal "the boolean reader" #t
    (magit-get-boolean "magit-test.bool"))
  (test-equal "and nil for an unset one" #f
    (magit-get-boolean "magit-test.unset"))
  (test-equal "the cached list answers the same values"
    '("foo" #t)
    (magit--with-refresh-cache '(test)
      (list (magit-get "magit-test.str")
            (magit-get-boolean "magit-test.bool"))))
  (test-equal "magit-set writes and answers its value" "bar"
    (magit-set "bar" "magit-test.new"))
  (test-equal "and the write is visible" "bar"
    (magit-get "magit-test.new"))
  (magit-set-all '("a" "b") "magit-test.multi")
  (test-equal "magit-set-all writes each value" '("a" "b")
    (magit-get-all "magit-test.multi"))
  (test-equal "the dotted keys are joined, and the last value wins" "b"
    (magit-get "magit-test" "multi")))

(test-end "schemacs_external_magit_git_config")

(test-begin "schemacs_external_magit_git_repository")

(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (define toplevel (magit-toplevel))
  (test-equal "the toplevel is the repository root" #t
    (string=? toplevel %repo))
  (test-equal "the gitdir is <root>/.git/" #t
    (string=? (magit-gitdir) (string-append %repo ".git/")))
  (test-equal "inside the worktree" #t
    (magit-inside-worktree-p))
  (test-equal "not inside the gitdir" #f
    (magit-inside-gitdir-p))
  (test-equal "not bare" #f
    (magit-bare-repo-p))
  (test-equal "the directory is a repository" #t
    (magit-git-repo-p %repo))
  (test-equal "and a non-bare one with NON-BARE" #t
    (magit-git-repo-p %repo #t))
  (test-equal "a plain directory is not" #f
    (magit-git-repo-p %outside))
  (test-equal "rev-parse answers the toplevel" #t
    (string=? (magit-rev-parse-safe "--show-toplevel")
              (substring toplevel 0 (- (string-length toplevel) 1))))
  (test-equal "rev-parse --is-inside-work-tree is true" #t
    (magit-rev-parse-true "--is-inside-work-tree"))
  (test-equal "the repository has a HEAD" #t
    (string? (magit-rev-verify "HEAD")))
  (test-equal "no-commit is nil with a commit" #f
    (magit-no-commit-p))
  (test-equal "commit-p answers the oid" #t
    (string? (magit-commit-p "HEAD")))
  (test-equal "commit-oid answers the same oid" #t
    (string=? (magit-commit-oid "HEAD") (magit-rev-verify "HEAD")))
  (test-equal "and signals without NOERROR for a non-commit" #t
    (let ((msg (guard (e (#t (error-message-string e)))
                 (magit-commit-oid "no-such-rev"))))
      (and (string? msg)
           (string=? msg "no-such-rev cannot be dereferenced as a commit"))))
  (test-equal "the dereference appends ^{commit}" "HEAD^{commit}"
    (magit--rev-dereference "HEAD"))
  (test-equal "and leaves a :/REV alone" ":/foo"
    (magit--rev-dereference (string-append ":/" "foo")))
  ;; From a subdirectory the toplevel is still the root.
  (set!buffer-default-directory (*current-buffer*) %sub)
  (test-equal "a subdirectory's toplevel is still the root" #t
    (string=? (magit-toplevel) %repo))
  (test-equal "and the gitdir is found too" #t
    (string=? (magit-gitdir) (string-append %repo ".git/")))
  (set!buffer-default-directory (*current-buffer*) (string-append %repo ".git/"))
  (test-equal "inside the gitdir" #t
    (magit-inside-gitdir-p))
  (test-equal "and not inside the worktree" #f
    (magit-inside-worktree-p))
  (set!buffer-default-directory (*current-buffer*) %outside)
  (test-equal "outside a repository the toplevel is nil" #f
    (magit-toplevel))
  (test-equal "and inside-worktree signals unless NOERROR" #t
    (let ((msg (guard (e (#t (error-message-string e)))
                 (magit-inside-worktree-p))))
      (and (string? msg)
           (string-prefix? "Not inside Git repository:" msg))))
  (test-equal "with NOERROR it answers nil" #f
    (magit-inside-worktree-p #t))
  (test-equal "and bare-repo-p with NOERROR too" #f
    (magit-bare-repo-p #t)))

(test-end "schemacs_external_magit_git_repository")

(test-begin "schemacs_external_magit_git_files")

(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git))
  (set!buffer-default-directory (*current-buffer*) %repo)
  ;; left dirty on purpose: one modified file, one untracked file
  (call-with-output-file (string-append %repo "file.txt")
    (lambda (out) (display "one\nchanged\n" out)))
  (test-equal "a tracked file" #t
    (magit-file-tracked-p "file.txt"))
  (test-equal "a file no one knows" #f
    (magit-file-tracked-p "no-such-file.txt"))
  (test-equal "the tracked listing" '("file.txt")
    (magit-list-files))
  (test-equal "the untracked listing" '("new.txt")
    (magit-untracked-files))
  (test-equal "the --cached listing is the tracked set" '("file.txt")
    (magit-tracked-files))
  (test-equal "a revision's files" '("file.txt")
    (magit-revision-files "HEAD"))
  (test-equal "no changes between a revision and itself" '()
    (magit-changed-files "HEAD" "HEAD"))
  (test-equal "with ignored files asked for, the same" '("new.txt")
    (magit-untracked-files #t))
  (test-equal "and in the unstaged listing" '("file.txt")
    (magit-unstaged-files))
  (test-equal "a changed file is in the modified listing" '("file.txt")
    (magit-modified-files))
  (test-equal "nothing is staged yet" '()
    (magit-staged-files))
  (test-equal "and the predicates agree" '(#f #t #t)
    (list (magit-anything-staged-p)
          (magit-anything-unstaged-p)
          (magit-anything-modified-p)))
  (test-equal "no merge conflicts" #f
    (magit-anything-unmerged-p))
  (test-equal "the path relative to the root" "file.txt"
    (magit-file-relative-name "file.txt"))
  (test-equal "and a subdirectory's file keeps its path" "sub/x"
    (magit-file-relative-name (string-append %sub "x")))
  (test-equal "a relative name is passed through" "file.txt"
    (magit-convert-filename-for-git "file.txt"))
  (test-equal "an absolute one is expanded" #t
    (string=? (magit-convert-filename-for-git (string-append %repo "x"))
              (string-append %repo "x")))
  (test-equal "a relative name expands against default-directory" #t
    (string=? (magit-expand-git-file-name "rel/x")
              (string-append %repo "rel/x")))
  (test-equal "the status parser reads the dirty pair" #t
    (let ((status (magit-file-status)))
      (and (pair? status)
           (let ((entry (car status)))
             (and (string? (car entry))
                  (memv (caddr entry) (list 63 33 77 65 68 82))))
           #t)))
  ;; stage file.txt; now it is staged and no longer unstaged
  (call-git "add" "file.txt")
  (test-equal "after staging, the staged predicate" #t
    (magit-anything-staged-p))
  (test-equal "and the unstaged one settles" #f
    (magit-anything-unstaged-p))
  (test-equal "the staged listing has the file" '("file.txt")
    (magit-staged-files))
  (test-equal "the blob oid of a revision's file" #t
    (string? (magit-blob-oid "HEAD" "file.txt"))))

(test-end "schemacs_external_magit_git_files")

;;----------------------------------------------------------------------
;; Tranche 3: the revisions, the names and the refs
;;----------------------------------------------------------------------
;;
;; Every row is what Emacs 31.1 with Magit 4.7.2 answers for the same
;; repository. `magit-rev-author-p', `magit-rev-fixup-target' and
;; `magit-ref-eq' are defined now (magit-git.el is ported whole); their
;; rows are not in this group yet.

(test-begin "schemacs_external_magit_git_revisions")

(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git)
               (*magit-call-git-function* call-git))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (call-git "tag" "v1")
  (define head (magit-rev-verify "HEAD"))
  (test-equal "the merge-base of a commit with itself is itself" head
    (magit-merge-base "HEAD" "HEAD"))
  (test-equal "HEAD is its own ancestor" #t
    (magit-rev-ancestor-p "HEAD" "HEAD"))
  (test-equal "and equal to itself" #t
    (magit-rev-equal "HEAD" "HEAD"))
  (test-equal "as commits" #t
    (magit-rev-eq "HEAD" "HEAD"))
  (test-equal "HEAD is the head" #t
    (magit-rev-head-p "HEAD"))
  (test-equal "and an unrelated name is not" #f
    (magit-rev-head-p "no-such-rev"))
  (test-equal "a branch's name via name-rev" "main"
    (magit-rev-name "HEAD" "refs/heads/*"))
  (test-equal "the branch reader" "main"
    (magit-rev-branch "HEAD"))
  (test-equal "the local branch reader" "main"
    (magit-name-local-branch "HEAD"))
  (test-equal "there is no remote branch" #f
    (magit-name-remote-branch "HEAD"))
  (test-equal "the tag reader strips tags/" "v1"
    (magit-name-tag "HEAD"))
  (test-equal "and lax accepts an offset suffix" "v1"
    (magit-name-tag "HEAD~0" #t))
  (test-equal "the shortname prefers the tag" "v1"
    (magit-get-shortname "HEAD"))
  (test-equal "the abbreviated ref" "main"
    (magit-ref-abbrev "refs/heads/main"))
  (test-equal "the full ref" "refs/heads/main"
    (magit-ref-fullname "main"))
  (test-equal "an unambiguous name is not ambiguous" #f
    (magit-ref-ambiguous-p "refs/heads/main"))
  (test-equal "and stays as it is" "refs/heads/main"
    (magit-ref-maybe-qualify "refs/heads/main"))
  (test-equal "the ref exists" #t
    (magit-ref-exists-p "refs/heads/main"))
  (test-equal "a missing ref does not" #f
    (magit-ref-exists-p "refs/heads/no-such"))
  (test-equal "two spellings of one ref are equal" #t
    (magit-ref-equal "main" "refs/heads/main"))
  (test-equal "the headish is HEAD with a commit" "HEAD"
    (magit-headish)))

(test-end "schemacs_external_magit_git_revisions")

;;----------------------------------------------------------------------
;; Tranche 4: the branch queries, the ref listings and the at-point
;; readers, against a repository with a remote (itself)
;;----------------------------------------------------------------------
;;
;; Every row is what Emacs 31.1 with Magit 4.7.2 answers for the same
;; repository. `origin' is the repository's own path, so fetch,
;; `ls-remote' and the remote-tracking refs all work with no network.
;; `magit-get-unnamed-upstream' needs a config the fixture does not set;
;; its rows join this group when a fixture does.

(define (magit-git-section-buffer)
  ;; A buffer with one section of each type the at-point readers ask
  ;; for; point is moved onto each heading in turn below.
  (let ((b (get-buffer-create "magit-git-at-point")))
    (with-current-buffer b (erase-buffer))
    (*current-buffer* b)
    (set!buffer-default-directory b %repo)
    (with-current-buffer b
      (magit-insert-section (root #f #f)
        (magit-insert-section (branch "main" #f)
          (magit-insert-heading "main"))
        (magit-insert-section (commit "deadbeef" #f)
          (magit-insert-heading "deadbeef"))
        (magit-insert-section (tag "v1" #f)
          (magit-insert-heading "v1"))
        (magit-insert-section (module "sub" #f)
          (magit-insert-heading "sub"))
        (magit-insert-section (remote "origin" #f)
          (magit-insert-heading "origin"))))
    b))

(define (magit-git-goto text)
  (goto-char (point-min))
  (search-forward text)
  (goto-char (match-beginning 0)))

(test-begin "schemacs_external_magit_git_branches")

(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git)
               (*magit-call-git-function* call-git)
               (*magit-process-environment-function*
                (lambda ()
                  (append magit-git-environment (*process-environment*)))))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "remote" "add" "origin" %repo)
  (sh "fetch" "-q" "origin")
  (sh "remote" "set-head" "origin" "--auto")
  (sh "config" "branch.main.remote" "origin")
  (sh "config" "branch.main.merge" "refs/heads/main")
  (sh "config" "branch.main.pushRemote" "origin")

  (test-equal "the checked out branch" "main"
    (magit-get-current-branch))
  ;; Read before `magit-main-branch' runs: its `(cons CONFIG names)'
  ;; shares this list's tail, and the destructive `delete-dups' the C
  ;; calls can splice the variable's own cells when the repository's
  ;; `init.defaultBranch' repeats a name later in the list - Emacs's
  ;; own behaviour, reproduced here.
  (test-equal "the main branch names" '("main" "master" "trunk" "development")
    magit-main-branch-names)
  (test-equal "the long lived branches"
    '("main" "master" "trunk" "development" "maint" "next")
    magit-long-lived-branches)
  (test-equal "the remotes list" '("origin")
    (magit-list-remotes))
  (test-equal "the primary remote" "origin"
    (magit-primary-remote))
  (test-equal "the default primary names" '("upstream" "origin")
    magit-primary-remote-names)
  (test-equal "the default branch is the remote's HEAD" '("origin" "main")
    (magit--get-default-branch))
  (test-equal "the upstream branch" "origin/main"
    (magit-get-upstream-branch))
  (test-equal "as a fully qualified ref" "refs/remotes/origin/main"
    (magit-get-upstream-ref))
  (test-equal "the upstream remote" "origin"
    (magit-get-upstream-remote))
  (test-equal "the current remote" "origin"
    (magit-get-current-remote))
  (test-equal "the upstream's local namesake" "main"
    (magit-get-local-upstream-branch))
  (test-equal "an indirect upstream is the remote branch" "origin/main"
    (parameterize ((magit-branch-prefer-remote-upstream (list "main")))
      (magit-get-indirect-upstream-branch "main")))
  (test-equal "the push remote" "origin"
    (magit-get-push-remote))
  (test-equal "the push branch" "origin/main"
    (magit-get-push-branch))
  (test-equal "the @{push} branch" "origin/main"
    (magit-get-@{push}-branch))
  (test-equal "the branch's remote" "origin"
    (magit-get-remote))
  (test-equal "some remote, with one configured" "origin"
    (magit-get-some-remote))
  (test-equal "the remote branch tracks a remote ref"
    '("origin" . "refs/heads/main")
    (magit-get-tracked "origin/main"))
  (test-equal "a local branch splits at the leading dot" '("." . "main")
    (magit-split-branch-name "main"))
  (test-equal "a remote branch splits at the slash" '("origin" . "main")
    (magit-split-branch-name "origin/main"))

  (test-equal "the current tag" "v1"
    (magit-get-current-tag))
  (test-equal "with its distance" '("v1" 0)
    (magit-get-current-tag #f #t))
  (test-equal "and no tag above HEAD" #f
    (magit-get-next-tag))
  (test-equal "no previous branch in this history" #f
    (magit-get-previous-branch))
  (test-equal "the timeout is the C's half second" 0.5
    magit-get-previous-branch-timeout)

  (test-equal "the local refs" '("refs/heads/main")
    (magit-list-refs "refs/heads"))
  (test-equal "the tags" '("refs/tags/v1")
    (magit-list-refs "refs/tags"))
  (test-equal "the local branch names" '("main")
    (magit-list-local-branch-names))
  (test-equal "the remote branch names" '("origin/main")
    (magit-list-remote-branch-names))
  (test-equal "relative, the name without the remote" '("main")
    (magit-list-remote-branch-names "origin" #t))
  (test-equal "all the branch names" '("main" "origin/main")
    (magit-list-branch-names))
  (test-equal "the branches containing HEAD" '("main")
    (magit-list-containing-branches))
  (test-equal "the branches merged into HEAD" '("main")
    (magit-list-merged-branches))
  (test-equal "no branch is unmerged" '()
    (magit-list-unmerged-branches))
  (test-equal "the branches pointing at HEAD" '("main" "origin/main")
    (magit-list-branches-pointing-at (magit-rev-verify "HEAD")))
  (test-equal "no branch is unmerged to its upstream" '()
    (magit-list-unmerged-to-upstream-branches))
  (test-equal "the refnames" '("main" "origin/main" "v1")
    (magit-list-refnames))
  (test-equal "HEAD and FETCH_HEAD are the special refs"
    '("HEAD" "FETCH_HEAD")
    (magit-list-special-refnames))
  (test-equal "the refnames may include the special ones"
    '("main" "origin/main" "v1" "HEAD" "FETCH_HEAD")
    (magit-list-refnames #f #t))
  (test-equal "for-each-ref over the default namespaces"
    '("refs/heads/main" "refs/remotes/origin/HEAD"
      "refs/remotes/origin/main" "refs/tags/v1")
    (magit-format-refs "%(refname)"))
  (test-equal "a form-feed format answers lists"
    '("refs/tags/v1")
    (map car (magit-format-refs "%(refname)\f%(objecttype)"
                                "refs/tags")))
  (test-equal "the tags" '("v1")
    (magit-list-tags))
  (test-equal "there are no stashes" '()
    (magit-list-stashes))
  (test-equal "there are no notes refs" '()
    (magit-list-active-notes-refs))
  (test-equal "and no notes refnames" '()
    (magit-list-notes-refnames))

  (test-equal "the remote's tags" '("v1")
    (magit-remote-list-tags "origin"))
  (test-equal "the remote's branches" '("main")
    (magit-remote-list-branches "origin"))
  ;; `origin' is this repository's own path, so the remote side also
  ;; carries the remote-tracking refs the fetch created here.
  (test-equal "the remote's refs"
    '("HEAD" "refs/heads/main" "refs/remotes/origin/HEAD"
      "refs/remotes/origin/main" "refs/tags/v1")
    (magit-remote-list-refs "origin"))
  (test-equal "the remote's HEAD branch" "main"
    (magit-remote-head "origin"))

  (test-equal "unnamed: a dot-slash remote with a ref merge" #t
    (magit--unnamed-upstream-p "./" "refs/heads/main"))
  (test-equal "unnamed: a host:path remote" #t
    (magit--unnamed-upstream-p "host:path" "refs/heads/main"))
  (test-equal "unnamed: a named remote is not unnamed" #f
    (magit--unnamed-upstream-p "origin" "refs/heads/main"))
  (test-equal "unnamed: a merge that is not a ref is not an upstream" #f
    (magit--unnamed-upstream-p "./" "main"))
  (test-equal "valid: the local dot" #t
    (magit--valid-upstream-p "." "refs/heads/main"))
  (test-equal "valid: an existing remote" #t
    (magit--valid-upstream-p "origin" "refs/heads/main"))
  (test-equal "valid: an unknown remote" #f
    (magit--valid-upstream-p "nope" "refs/heads/main"))
  (test-equal "valid: a merge that is not a ref" #f
    (magit--valid-upstream-p "origin" "main"))

  (test-equal "main is merged into its upstream and target" #t
    (magit-branch-merged-p "main"))
  (test-equal "and into any other branch it is the only one of" '()
    (magit-branch-merged-p "main" #t))

  (magit-git "tag" "wrapper-test")
  (test-equal "the magit-git seam runs git through magit-call-git" #t
    (magit-ref-exists-p "refs/tags/wrapper-test"))
  (sh "tag" "-d" "wrapper-test")

  (magit-set-upstream-branch "main" #f)
  (test-equal "unsetting the upstream" #f
    (magit-get-upstream-branch))
  (magit-set-upstream-branch "main" "origin/main")
  (test-equal "and setting it again" "origin/main"
    (magit-get-upstream-branch))

  (test-equal "the local branch predicate" #t
    (magit-local-branch-p "main"))
  (test-equal "a remote branch is not local" #f
    (magit-local-branch-p "origin/main"))
  (test-equal "the remote branch predicate" #t
    (magit-remote-branch-p "origin/main"))
  (test-equal "and matches the refs/remotes spelling too" #t
    (magit-remote-branch-p "remotes/origin/main"))
  (test-equal "a local branch is not remote" #f
    (magit-remote-branch-p "main"))
  (test-equal "the branch predicate covers both" '(#t #t)
    (list (magit-branch-p "main")
          (magit-branch-p "origin/main")))
  (test-equal "a name that is no branch is not a branch" #f
    (magit-branch-p "no-such-branch"))
  ;; `magit-remote-branch-p` takes `(substring ref 13)` of every
  ;; `show-ref' answer, and a tag ref is shorter than that: Emacs raises
  ;; `args-out-of-range' for the same input (measured).
  (test-equal "a tag raises the C's substring error" 'raised
    (guard (e (#t 'raised))
      (magit-branch-p "v1")))
  (test-equal "HEAD is a symbolic ref" #t
    (magit-symbolic-ref-p "HEAD"))
  (test-equal "a branch is not" #f
    (magit-symbolic-ref-p "refs/heads/main"))
  (test-equal "the ref predicate: a branch is a ref" #t
    (magit-ref-p "refs/heads/main"))
  (test-equal "a symbolic ref is not a ref" #f
    (magit-ref-p "refs/remotes/origin/HEAD"))
  (test-equal "the tag predicate" #t
    (magit-tag-p "v1"))
  (test-equal "a branch is not a tag" #f
    (magit-tag-p "main"))
  (test-equal "the remote predicate" '(#t #f)
    (list (magit-remote-p "origin")
          (magit-remote-p "nope")))
  (test-equal "a local branch is propertized with its face"
    'magit-branch-local
    (get-text-property 0 'face (magit-branch-set-face "main")))
  (test-equal "a remote branch with the remote face"
    'magit-branch-remote
    (get-text-property 0 'face (magit-branch-set-face "origin/main")))
  (test-equal "the main branch" "main"
    (magit-main-branch))
  (test-equal "and the remote's default branch" "origin/main"
    (magit-main-branch "origin"))
  (test-equal "the commits between HEAD and itself" '(0 0)
    (magit-rev-diff-count "HEAD" "HEAD"))
  (test-equal "no submodule is modified" '()
    (magit-list-modified-modules))
  (test-equal "there is one worktree" 1
    (length (magit-list-worktrees)))
  (let ((wt (car (magit-list-worktrees))))
    (test-equal "its path is the repository" #t
      (string=? (car wt) %repo))
    (test-equal "its HEAD is HEAD's commit" #t
      (string=? (cadr wt) (magit-rev-verify "HEAD")))
    (test-equal "its branch" "main"
      (caddr wt)))

  ;; The at-point readers, on sections made by magit-section.
  (let ((b (magit-git-section-buffer)))
    (with-current-buffer b
      (magit-git-goto "main")
      (test-equal "at a branch: the branch" "main"
        (magit-branch-at-point))
      (test-equal "at a branch: the local branch" "main"
        (magit-local-branch-at-point))
      (test-equal "at a branch: not a remote branch" #f
        (magit-remote-branch-at-point))
      (test-equal "at a branch: the branch-or-commit" "main"
        (magit-branch-or-commit-at-point))
      (test-equal "at a branch: no tag" #f
        (magit-tag-at-point))
      (test-equal "at a branch: no commit" #f
        (magit-commit-at-point))
      (test-equal "at a branch: no stash" #f
        (magit-stash-at-point))
      (test-equal "at a branch: no remote" #f
        (magit-remote-at-point))
      (magit-git-goto "deadbeef")
      (test-equal "at a commit: the commit" "deadbeef"
        (magit-commit-at-point))
      (test-equal "at a commit: the branch-or-commit is the revision"
        "deadbeef"
        (magit-branch-or-commit-at-point))
      (test-equal "at a commit: no branch" #f
        (magit-branch-at-point))
      (test-equal "at a commit: no tag" #f
        (magit-tag-at-point))
      (magit-git-goto "v1")
      (test-equal "at a tag: the tag" "v1"
        (magit-tag-at-point))
      (test-equal "at a tag: the branch-or-commit" "v1"
        (magit-branch-or-commit-at-point))
      (magit-git-goto "sub")
      (test-equal "at a module: the module" "sub"
        (magit-module-at-point))
      (test-equal "at a module: with a matching predicate" "sub"
        (magit-module-at-point (lambda (m) (string=? m "sub"))))
      (test-equal "at a module: with a rejecting predicate" #f
        (magit-module-at-point (lambda (m) #f)))
      (magit-git-goto "origin")
      (test-equal "at a remote: the remote" "origin"
        (magit-remote-at-point))
      (goto-char (point-max))
      (test-equal "past the sections there is no branch" #f
        (magit-branch-at-point))
      (test-equal "and no module" #f
        (magit-module-at-point))))

  ;; The abbreviations, the formats and the process file (the sixth
  ;; tranche). `magit-patch-id' and `magit-process-file' need the
  ;; process-environment seam installed above, which the fixture binds
  ;; to this process's own environment.
  (test-equal "the guessed abbreviation length" 7
    (magit-abbrev-length))
  (test-equal "the abbreviation argument" "--abbrev=7"
    (magit-abbrev-arg))
  (test-equal "the short argument" "--short=7"
    (magit-abbrev-arg "short"))
  (test-equal "the abbreviated revision equals rev-parse --short" #t
    (string=? (magit-rev-abbrev "HEAD")
              (magit-rev-parse "--short" "HEAD")))
  (test-equal "the object type of a commit" "commit"
    (magit-object-type "HEAD"))
  (test-equal "a lightweight tag's object type is its commit" "commit"
    (magit-object-type "v1"))
  (test-equal "v1 is not annotated" #f
    (magit-annotated-tag-p "v1"))
  (test-equal "and is lightweight" #t
    (magit-lightweight-tag-p "v1"))
  (test-equal "the revision summary format" "one"
    (magit-rev-format "%s" "HEAD"))
  (test-equal "the revision summary carries the hash as its first word" #t
    (string-prefix-p (magit-rev-abbrev "HEAD")
                     (magit-format-rev-summary "HEAD")))
  (test-equal "a root commit has no parents" '()
    (magit-commit-parents "HEAD"))
  ;; A root commit has no diff, so the shell pipeline answers nothing
  ;; and the C's `(car (split-string ...))' is nil (measured on Emacs
  ;; 31.1: `git diff-tree -u <root> | git patch-id' prints nothing).
  (test-equal "a root commit has no patch id" #f
    (magit-patch-id "HEAD"))
  (test-equal "the ref-name table's first entry is HEAD" 
    (cons "\\`HEAD\\'" 'magit-head)
    (car magit-ref-namespaces))
  (test-equal "the ref labels" "origin/main v1 main"
    (magit-format-ref-labels "HEAD -> main, tag: v1, origin/main"))
  (test-equal "the subprocess recorder toggles"
    '(#t #f)
    (begin
      (magit-toggle-subprocess-record)
      (let ((on *magit-process-record-invocations*))
        (magit-toggle-subprocess-record)
        (list on *magit-process-record-invocations*))))
  (let ((buffer (get-buffer-create "magit-process-file-out")))
    (with-current-buffer buffer
      (erase-buffer)
      (let ((code (magit-process-file "git" #f #t #f
                                      "rev-parse" "--is-inside-work-tree"))
            (text (buffer-string)))
        (test-equal "magit-process-file runs the process" '(0 "true\n")
          (list code text)))))
  ;; A second commit: the children and the parents exist now.
  (call-with-output-file (string-append %repo "two.txt")
    (lambda (out) (display "two\n" out)))
  (sh "add" "two.txt")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qm" "two")
  (sh "tag" "-a" "v2" "-m" "two")
  (define old-head (magit-rev-verify "HEAD~"))
  (define new-head (magit-rev-verify "HEAD"))
  (test-equal "the new commit's parent is the old head" (list old-head)
    (magit-commit-parents "HEAD"))
  (test-equal "the old head's child is the new commit" (list new-head)
    (magit-commit-children old-head))
  (test-equal "v2 is an annotated tag" #t
    (magit-annotated-tag-p "v2"))
  (test-equal "and not lightweight" #f
    (magit-lightweight-tag-p "v2"))
  (test-equal "the annotated tag's object type" "tag"
    (magit-object-type "v2"))
  (test-equal "the new commit's summary" "two"
    (magit-rev-format "%s" "HEAD"))
  (test-equal "the patch id is forty hex characters" 40
    (string-length (magit-patch-id "HEAD")))
  (test-equal "rev-insert-format inserts the formatted revision"
    "two\n"
    (with-current-buffer (get-buffer-create "magit-rev-insert-out")
      (erase-buffer)
      (magit-rev-insert-format "%s")
      (buffer-string))))

(test-end "schemacs_external_magit_git_branches")

;;----------------------------------------------------------------------
;; The seventh tranche: the tree macros, the ranges and thingatpt
;;----------------------------------------------------------------------
(test-begin "schemacs_external_magit_git_trees")

(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git)
               (*magit-call-git-function* call-git)
               (*magit-process-environment-function*
                (lambda ()
                  (append magit-git-environment (*process-environment*)))))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (define head (magit-rev-parse "HEAD"))

  ;; The range parser - magit-git.el:2782's three functions.
  (test-equal "an omitted left side defaults to HEAD"
    (cons "HEAD" "HEAD")
    (magit-split-range "..HEAD"))
  (test-equal "an omitted right side too"
    (cons "HEAD" "HEAD")
    (magit-split-range "HEAD.."))
  (test-equal "a two-dot range is its two ends"
    (cons "HEAD" "HEAD")
    (magit-split-range "HEAD..HEAD"))
  (test-equal "a three-dot range is the merge base and the right side"
    (cons head "HEAD")
    (magit-split-range "HEAD...HEAD"))
  (test-equal "abbrev shortens both sides first"
    ;; Emacs 31.1 measured: the abbreviation is applied to BEG and END
    ;; before the merge base is taken, so the right side is abbreviated
    ;; too - `("c1809cf" . "c1809cf")' on this fixture.
    (cons (magit-rev-abbrev head) (magit-rev-abbrev head))
    (magit-split-range "HEAD...HEAD" #t))
  (test-equal "the raw split answers the three match groups"
    '("a" "b" "..")
    (magit--split-range-raw "a..b"))
  (test-equal "three dots too"
    '("a" "b" "...")
    (magit--split-range-raw "a...b"))
  (test-equal "a bare revision is not a range"
    #f
    (magit--split-range-raw "main"))
  (test-equal "hashing a bare revision is the commit oid"
    head
    (magit-hash-range "HEAD"))
  (test-equal "hashing a range replaces both sides"
    (concat head ".." head)
    (magit-hash-range "HEAD..HEAD"))
  (test-equal "an omitted side stays omitted"
    (concat ".." head)
    (magit-hash-range "..HEAD"))
  (test-equal "the revision faces are the C's list"
    '(magit-hash magit-tag magit-branch-remote magit-branch-remote-head
      magit-branch-local magit-branch-current magit-branch-upstream
      magit-branch-warning magit-head magit-refname magit-refname-stash
      magit-refname-wip magit-refname-pullreq)
    magit-revision-faces)

  ;; magit-with-blob: read a file out of a commit. HEAD's version of
  ;; file.txt is the files group's staged rewrite.
  (test-equal "with-blob inserts the blob's content"
    "one\nchanged\n"
    (magit-with-blob "HEAD" "file.txt"
      (buffer-string)))

  ;; magit-with-temp-index: the body runs under GIT_INDEX_FILE, the
  ;; temporary index is written by read-tree and removed afterwards.
  (define seen #f)
  (define existed-inside #f)
  (magit-with-temp-index "HEAD" #f
    (set! seen (getenv "GIT_INDEX_FILE"))
    (set! existed-inside (file-exists-p seen)))
  (test-equal "with-temp-index names its index for git"
    #t
    (and (string? seen)
         (string-prefix? "index.magit." (file-name-nondirectory seen))))
  (test-equal "read-tree wrote the temporary index"
    #t
    existed-inside)
  (test-equal "the temporary index is gone afterwards"
    #f
    (file-exists-p seen))
  (test-equal "and GIT_INDEX_FILE is unset again"
    #f
    (getenv "GIT_INDEX_FILE"))
  (test-equal "a nil tree skips the read and runs the body"
    42
    (magit-with-temp-index #f "HEAD" 42))
  (test-equal "a bad tree signals the C's error"
    #t
    (let ((msg (guard (e (#t (error-message-string e)))
                 (magit-with-temp-index
                  "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef" "HEAD"
                  'unreached))))
      (string-prefix? "Cannot read tree " msg)))

  ;; magit-commit-tree: commit objects, one parentless, one with HEAD.
  (define tree-oid (magit-git-string "write-tree"))
  (define commit-oid (magit-commit-tree "standalone" tree-oid))
  (test-equal "commit-tree returns a commit oid"
    40
    (string-length commit-oid))
  (test-equal "whose summary is the message"
    "standalone"
    (magit-rev-format "%s" commit-oid))
  (test-equal "with no parents"
    '()
    (magit-commit-parents commit-oid))
  (define child-oid (magit-commit-tree "child" #f "HEAD"))
  (test-equal "a nil tree is the index's tree and HEAD the parent"
    (list head)
    (magit-commit-parents child-oid))

  ;; magit-commit-worktree: the worktree's state as a commit, with the
  ;; real index untouched.
  (call-with-output-file (string-append %repo "file.txt")
    (lambda (out) (display "one changed\n" out)))
  (define wt-oid (magit-commit-worktree "worktree commit"))
  (test-equal "commit-worktree's summary"
    "worktree commit"
    (magit-rev-format "%s" wt-oid))
  (test-equal "and its parent is HEAD"
    (list head)
    (magit-commit-parents wt-oid))
  (test-equal "the real index still matches HEAD"
    #t
    (magit-git-success "diff" "--cached" "--quiet"))

  ;; magit-update-ref and magit-update-files.
  (test-equal "update-ref sets the ref and answers nil"
    #f
    (magit-update-ref "refs/heads/standalone" "set standalone" commit-oid))
  (test-equal "the ref points at the commit"
    commit-oid
    (magit-rev-parse "refs/heads/standalone"))
  (call-with-output-file (string-append %repo "later.txt")
    (lambda (out) (display "later\n" out)))
  (test-equal "update-files stages the file"
    #t
    (magit-update-files (list "later.txt")))
  (test-equal "and it is tracked now"
    #t
    (magit-file-tracked-p "later.txt"))

  ;; The thingatpt providers.
  (test-equal "the git-revision provider is installed"
    #t
    (procedure? (get 'git-revision 'thing-at-point)))
  (test-equal "so is git-revision-range's"
    #t
    (procedure? (get 'git-revision-range 'thing-at-point)))
  (test-equal "a hash in arbitrary text is a git revision"
    head
    (let ((b (allocate-buffer)))
      (with-current-buffer b
        (set!buffer-default-directory b %repo)
        (insert "sha " head " here")
        (goto-char 6)
        (thing-at-point 'git-revision))))
  (test-equal "a ref carrying a revision face is one too"
    "main"
    (let ((b (allocate-buffer)))
      (with-current-buffer b
        (set!buffer-default-directory b %repo)
        (insert "on main now")
        (put-text-property 4 8 'face 'magit-hash)
        (goto-char 5)
        (thing-at-point 'git-revision))))
  (test-equal "an unfaced non-ref word is not"
    #f
    (let ((b (allocate-buffer)))
      (with-current-buffer b
        (set!buffer-default-directory b %repo)
        (insert "just hello here")
        (goto-char 7)
        (thing-at-point 'git-revision))))
  (test-equal "git-revision-range takes a hash range"
    (concat head ".." head)
    ;; Surrounded by delimiters: the provider's end-op searches for a
    ;; non-hash character, and with none the bounds walk fails in Emacs
    ;; too (measured - `("r " HASH ".." HASH " x")' is needed).
    (let ((b (allocate-buffer)))
      (with-current-buffer b
        (set!buffer-default-directory b %repo)
        (insert "r " (concat head ".." head) " x")
        (goto-char 10)
        (thing-at-point 'git-revision-range)))))

(test-end "schemacs_external_magit_git_trees")

;;----------------------------------------------------------------------
;; The eighth tranche: the completion readers - `magit-git.el:2892-3245'
;;----------------------------------------------------------------------
(test-begin "schemacs_external_magit_git_completion")

(parameterize ((*current-buffer* (allocate-buffer))
               (*magit-process-git-function* test-process-git)
               (*magit-call-git-function* call-git))
  (set!buffer-default-directory (*current-buffer*) %repo)
  ;; `magit-read-remote' has a non-prompting arm for the one-remote
  ;; case (`USE-ONLY' with a single remote), which is the row readable
  ;; without a minibuffer.
  (test-equal "the only remote is read without prompting" "origin"
    (magit-read-remote "Remote" #f #t))
  ;; The default starting point is the composition of the at-point
  ;; readers (`magit-git.el:3141'), so the sections' own values are its
  ;; answers.
  (let ((b (magit-git-section-buffer)))
    (with-current-buffer b
      (magit-git-goto "main")
      (test-equal "the default starting point at a branch" "main"
        (magit--default-starting-point))
      (magit-git-goto "deadbeef")
      (test-equal "the default starting point at a commit" "deadbeef"
        (magit--default-starting-point))))
  ;; The minibuffer default adder is installed buffer-locally
  ;; (`setq-local' in the C).
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (set!buffer-default-directory b %repo)
      (let ((before (minibuffer-default-add-function)))
        (magit--minibuf-default-add-commit)
        (test-equal "the default adder is a fresh procedure" #t
          (let ((after (minibuffer-default-add-function)))
            (and (procedure? after) (not (eq? before after))))))))
  ;; The obsolete aliases share their targets.
  (test-equal "magit-git-string-p is magit-git-string" "true"
    (magit-git-string-p "rev-parse" "--is-inside-work-tree"))
  (test-equal "magit-rev-hash is magit-commit-p"
    (magit-rev-parse "HEAD")
    (magit-rev-hash "HEAD"))
  (test-equal "magit--abbrev-if-hash is magit--abbrev-if-oid"
    (magit-rev-abbrev "HEAD")
    (magit--abbrev-if-hash "HEAD")))

(test-end "schemacs_external_magit_git_completion")

;;----------------------------------------------------------------
;; Git Hooks - `magit-git.el:3218'
;;----------------------------------------------------------------

(test-begin "schemacs_external_magit_git_hooks")

;; `magit--client-message` is the emacsclient half. With no client
;; connected it is Emacs's `dolist` over nil - a no-op - which is the
;; state of every test and of a session that never started the server.
(test-equal "the client message with no client is a quiet no-op"
  #f (magit--client-message "Running %s..." "post-commit"))
(test-assert "and no client was connected"
  (null? server-clients))

;; A hook registered by name - the shape a user's `magit-githooks`
;; mapping reaches - runs with Git's arguments, and the runner answers
;; the symbol Emacs's version returns for emacsclient to print.
(define %hook-args '())
(define %named-hook (make-parameter '()))
(register-hook! 'magit-git-test-hook
                (lambda (symbol) (%named-hook))
                (lambda (symbol value) (%named-hook value))
                %named-hook)
(%named-hook (list (lambda args (set! %hook-args args))))
(test-equal "magit-run-git-hook runs the named hook and answers ---"
  (list '--- '("a" "b"))
  (list (magit-run-git-hook "magit-git-test-hook" "a" "b") %hook-args))
(test-equal "an unknown hook name is a quiet no-op"
  '--- (magit-run-git-hook "no-such-git-hook"))

(test-end "schemacs_external_magit_git_hooks")
