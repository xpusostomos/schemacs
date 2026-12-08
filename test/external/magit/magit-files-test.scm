;; Tests for `(schemacs external magit magit-files)' - Find Blob and the
;; blob buffer (`magit-files.el:38-359'), and the Update Index / Find
;; Config / File Dispatch / Blob Mode / File Commands / Read File
;; sections (`:362-830') - with the process layer supplied by the test,
;; as `magit-git-test.scm' does.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first:
;; the blob buffer names, the two blob walks against the same
;; two-commit repository the fixture below builds, the read-file-choice
;; rows, the map's two answers and the layout's shape.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) call-with-output-file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) string-contains)
 (only (schemacs external magit magit-files)
       magit--blob-buffer-name magit-find-file-noselect
       *magit--blob-cache-limit* *magit--blob-cache-timeout*
       *magit--blob-cache-interval* magit--blob-cache magit--blob-cache-put
       magit--blob-cache-remove magit-find-blob-hook
       magit-read-file-choice magit-read-file-hist magit-blob-visit
       magit-blob-successor magit-blob-ancestor magit-blob-mode
       magit-blob-mode-variable magit-blob-mode-map magit-blob-previous
       magit-blob-next magit-file-dispatch
       magit-file-stage magit-file-unstage magit-file-untrack
       magit-file-rename magit-file-delete magit-file-checkout
       magit-find-file-noselect-1 magit-find-file-index-noselect)
 (only (schemacs external magit magit-diff)
       *magit-find-file-noselect-function*)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-rev-abbrev)
 (only (schemacs external magit magit-log) *magit-blob-visit-function*
       *magit-read-file-from-rev-function*)
 (only (schemacs callproc) call-process)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* current-buffer
       set!buffer-default-directory buffer-read-only?
       buffer-local-value get-buffer-create with-current-buffer buffer-name)
 (only (schemacs files) make-temp-file)
 (only (schemacs keymap) lookup-key)
 (only (schemacs subr) kbd error-message-string)
 (only (schemacs minibuffer) history?)
 (only (schemacs symbol-props) get)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs transient) transient--get-children))

(define %repo (string-append (make-temp-file "magit-files-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

;; Two commits that both touch f.txt, so a blob walk has somewhere to go.
(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "-c" "init.defaultBranch=main" "init" "-q")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (out) (display "one\n" out)))
  (sh "add" "f.txt")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qm" "one")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (out) (display "two\n" out)))
  (sh "add" "f.txt")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qm" "two"))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buf (get-buffer-create "*magit-files-test*"))

(test-begin "schemacs_external_magit_magit_files")

;;------------------------------------------------------------------
;; Blob buffer names and the cache
;;------------------------------------------------------------------
(test-equal "the blob buffer name is quote-wrapped and slash-substituted"
  '("/tmp/em-repo2/a/b.txt.~abc1234def~"
    " /tmp/em-repo2/a/b.txt.~abc1234def~")
  (list (magit--blob-buffer-name "abc1234def" "/tmp/em-repo2/a/b.txt")
        (magit--blob-buffer-name "abc1234def" "/tmp/em-repo2/a/b.txt" #t)))

(test-equal "a relative name is measured from the toplevel"
  "f.txt.~abc1234def~"
  (parameterize ((*current-buffer* %buf)
                 (*magit-process-git-function* test-process-git))
    (with-current-buffer %buf
      (set!buffer-default-directory (current-buffer) %repo)
      (magit--blob-buffer-name "abc1234def" (string-append %repo "f.txt")
                               #f #t))))

(test-equal "the cache options keep their defaults"
  '(100 1800 600)
  (list (*magit--blob-cache-limit*) (*magit--blob-cache-timeout*)
        (*magit--blob-cache-interval*)))

(test-assert "the find-file-noselect seam is installed"
  (eq? (*magit-find-file-noselect-function*) magit-find-file-noselect))

(test-assert "the blob-visit and read-file-from-rev seams are installed"
  (and (eq? (*magit-blob-visit-function*) magit-blob-visit)
       (procedure? (*magit-read-file-from-rev-function*))
       #t))

(test-equal "putting and removing a buffer in the cache"
  '(1 0)
  (let ((b (get-buffer-create "*blob-test*")))
    (magit--blob-cache-put b)
    (let ((after-put (length magit--blob-cache)))
      (magit--blob-cache-remove b)
      (list after-put (length magit--blob-cache)))))

;;------------------------------------------------------------------
;; The read-file-choice rows
;;------------------------------------------------------------------
(test-equal "one candidate is answered without prompting"
  "a"
  (magit-read-file-choice "P" '("a")))

(test-equal "no candidates is the plain error"
  "No file choices"
  (guard (e (#t (error-message-string e)))
    (magit-read-file-choice "P" '())))

(test-equal "a custom error is used when given"
  "Custom!"
  (guard (e (#t (error-message-string e)))
    (magit-read-file-choice "P" '() "Custom!")))

(test-assert "the read-file history is a history record"
  (history? magit-read-file-hist))

;;------------------------------------------------------------------
;; The blob walks
;;------------------------------------------------------------------
(parameterize ((*current-buffer* %buf)
               (*magit-process-git-function* test-process-git))
  (with-current-buffer %buf
    (set!buffer-default-directory (current-buffer) %repo)
    (test-equal "the worktree's ancestor is the HEAD blob"
      (list (magit-rev-abbrev "HEAD") "f.txt")
      (magit-blob-ancestor "{worktree}" "f.txt"))
    ;; The HEAD blob's ancestor is the previous commit that touched the
    ;; file - here HEAD~1, whose hash the walk must answer.
    (test-equal "HEAD's ancestor is the previous change to the file"
      (list (magit-rev-abbrev "HEAD~1") "f.txt")
      (magit-blob-ancestor (magit-rev-abbrev "HEAD") "f.txt"))
    (test-equal "the worktree has no successor"
      #f
      (magit-blob-successor "{worktree}" "f.txt"))
    (test-equal "the index's successor is the worktree"
      '("{worktree}" "f.txt")
      (magit-blob-successor "{index}" "f.txt"))))

;;------------------------------------------------------------------
;; Blob mode, its map and the two suffix commands
;;------------------------------------------------------------------
(test-equal "magit-blob-mode sets both the read-only flag and its state"
  '(#t #t #t #f #f)
  (parameterize ((*current-buffer* %buf))
    (with-current-buffer %buf
      (magit-blob-mode 1)
      (let ((on (list (buffer-read-only? (current-buffer))
                      (buffer-local-value (current-buffer)
                                          'read-only-mode--state #f)
                      (magit-blob-mode-variable))))
        (magit-blob-mode -1)
        (append on
                (list (buffer-read-only? (current-buffer))
                      (magit-blob-mode-variable)))))))

(test-assert "the map binds its commands and remaps read-only-mode"
  (and (eq? (lookup-key magit-blob-mode-map (kbd "p")) magit-blob-previous)
       (eq? (lookup-key magit-blob-mode-map (kbd "n")) magit-blob-next)
       (eq? (lookup-key magit-blob-mode-map
                        (kbd "<remap> <read-only-mode>"))
            magit-blob-mode)
       #t))

(test-assert "the two blob suffixes are transient suffixes"
  (and (get 'magit-blob-previous 'transient--suffix)
       (get 'magit-blob-next 'transient--suffix)
       #t))

;;------------------------------------------------------------------
;; The File Dispatch layout
;;------------------------------------------------------------------
(test-equal "the dispatch has the two :if / :if-not groups"
  2
  (length (transient--get-children 'magit-file-dispatch)))

(test-equal "the first group is guarded by magit-file-relative-name"
  '(:if magit-file-relative-name)
  (vector-ref (car (transient--get-children 'magit-file-dispatch)) 1))

(test-equal "the first column's keys and commands are Emacs's"
  '(("  s" "  s" "  u" "  u" ", x" ", r" ", k" ", c")
    (magit-file-stage magit-dired-stage magit-file-unstage
     magit-dired-unstage magit-file-untrack magit-file-rename
     magit-file-delete magit-file-checkout))
  (let* ((group (car (transient--get-children 'magit-file-dispatch)))
         (col (car (vector-ref group 2)))
         (kids (vector-ref col 2)))
    (list (map (lambda (s) (plist-get (cdr s) ':key)) kids)
          (map (lambda (s) (plist-get (cdr s) ':command)) kids))))

;;------------------------------------------------------------------
;; The File Commands are commands; the obsolete names exist
;;------------------------------------------------------------------
(test-equal "the file commands are registered"
  '(#t #t #t #t #t #t)
  (map (lambda (name) (and (command-record-named name) #t))
       '("magit-file-stage" "magit-file-unstage" "magit-file-untrack"
         "magit-file-rename" "magit-file-delete" "magit-file-checkout")))

(test-assert "the obsolete aliases resolve to their targets"
  (and (command-record-named "magit-stage-buffer-file")
       (eq? magit-find-file-noselect-1 magit-find-file-noselect)
       #t))

(test-assert "magit-find-file-index-noselect visits the index blob"
  (parameterize ((*current-buffer* %buf)
                 (*magit-process-git-function* test-process-git))
    (with-current-buffer %buf
      (set!buffer-default-directory (current-buffer) %repo)
      (let ((b (magit-find-file-index-noselect "f.txt")))
        (and b
             (string-contains (buffer-name b) "~")
             #t)))))

(test-end)
