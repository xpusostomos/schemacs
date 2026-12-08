;; Tests for `(schemacs external magit magit-apply)' tranche 1: the
;; options and the Apply commands' helpers.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs command) command-record-named)
 (only (schemacs subr) error-message-string)
 (only (schemacs buffer) allocate-buffer *current-buffer* current-buffer
       with-current-buffer set-buffer-local-value!)
 (only (schemacs external magit magit-apply)
       *magit-delete-by-moving-to-trash* *magit-unstage-committed*
       *magit-reverse-atomically* magit-post-stage-hook
       magit-post-unstage-hook *magit-am-function*
       *magit-patch-apply-function* *magit-run-before-change-functions*
       *magit-run-after-apply-functions*
       magit-run-before-change-functions magit-run-after-apply-functions
       magit-post-stage-hook-commands magit-post-unstage-hook-commands
       magit-stage magit-unstage magit-reverse magit-stage-files
       magit-stage-modified magit-copy-diff-as-kill
       magit-discard magit-discard-files magit-discard-files--delete
       magit-discard-apply magit-smerge-keep-current
       magit-smerge-keep-upper magit-smerge-keep-base
       magit-smerge-keep-lower magit-smerge-keep-all magit-call-smerge
       *smerge-functions* magit-reverse-in-index magit-apply
       magit-apply--section-content magit-apply-diffs magit-apply-diff
       magit-apply--adjust-hunk-new-starts magit-apply--adjust-hunk-new-start
       magit-apply-hunks magit-apply-hunk magit-apply-region
       magit-apply-patch magit-apply--get-selection magit-apply--get-diffs
       magit-apply--ignore-whitespace-p)
 (only (schemacs external magit magit-base) magit-file-section)
 (only (schemacs external magit magit-diff) set!magit-buffer-diff-args)
 (only (schemacs core eieio) oset))

(test-begin "schemacs_external_magit_magit_apply")

(test-equal "the apply options' defaults"
  '(#t #t #f)
  (list (*magit-delete-by-moving-to-trash*)
        (*magit-unstage-committed*)
        (*magit-reverse-atomically*)))

(test-equal "the two hooks start empty"
  '(() ())
  (list (magit-post-stage-hook) (magit-post-unstage-hook)))

(test-equal "the four seams start unset"
  '(#f #f #f #f)
  (list (*magit-am-function*) (*magit-patch-apply-function*)
        (*magit-run-before-change-functions*)
        (*magit-run-after-apply-functions*)))

;; The docstring's own example: applying the second and third hunks of
;; a three-hunk file renumbers the third's new start.
(test-equal "the later hunks' new starts are shifted by the first offset"
  '("@@ -10,6 +10,7 @@" "@@ -18,6 +19,7 @@")
  (magit-apply--adjust-hunk-new-starts
   '("@@ -10,6 +11,7 @@" "@@ -18,6 +20,7 @@")))

(test-equal "a single hunk's start is adjusted the same way"
  "@@ -10,6 +10,7 @@"
  (magit-apply--adjust-hunk-new-start "@@ -10,6 +11,7 @@"))

(test-equal "whitespace is ignored only for whole files of an unstaged change"
  '(#t #f #f #f)
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (set!magit-buffer-diff-args '("--ignore-all-space"))
      (let ((sec (magit-file-section)))
        (oset sec binary #f)
        (let ((a (and (magit-apply--ignore-whitespace-p sec 'unstaged 'file) #t))
              (c (and (magit-apply--ignore-whitespace-p sec 'committed 'file) #t))
              (d (and (magit-apply--ignore-whitespace-p sec 'unstaged 'hunk) #t)))
          (oset sec binary #t)
          (list a c d
                (and (magit-apply--ignore-whitespace-p sec 'unstaged 'file) #t)))))))

(test-assert "magit-apply is a command"
  (and (command-record-named "magit-apply") #t))

(test-equal "the post-hook command lists name the four commands"
  '(("magit-stage" "magit-stage-files" "magit-stage-modified" "magit-file-stage")
    ("magit-unstage" "magit-unstage-files" "magit-unstage-all"
     "magit-file-unstage"))
  (list magit-post-stage-hook-commands magit-post-unstage-hook-commands))

(test-equal "the wip hooks forward to their seams and are no-ops unset"
  '(() ((("f1") "stage")))
  (let ((calls '()))
    (let ((unset (magit-run-before-change-functions '("f1") "stage")))
      (parameterize ((*magit-run-before-change-functions*
                      (lambda (files task) (set! calls (cons (list files task) calls))))
                    (*magit-run-after-apply-functions* #f))
        (magit-run-before-change-functions '("f1") "stage")
        (magit-run-after-apply-functions '("f1") "stage"))
      (list (if unset (list unset) '()) (reverse calls)))))

(test-equal "the stage, unstage and reverse commands are registered"
  '(#t #t #t #t #t #t)
  (map (lambda (name) (and (command-record-named name) #t))
       '("magit-stage" "magit-stage-files" "magit-stage-modified"
         "magit-unstage" "magit-reverse" "magit-copy-diff-as-kill")))


(test-equal "the smerge commands and discard are registered"
  '(#t #t #t #t #t #t #t)
  (map (lambda (name) (and (command-record-named name) #t))
       '("magit-smerge-keep-current" "magit-smerge-keep-upper"
         "magit-smerge-keep-base" "magit-smerge-keep-lower"
         "magit-smerge-keep-all" "magit-discard" "magit-reverse-in-index")))

;; The unregistered-function path of `magit-call-smerge` needs a file
;; and a diff buffer before it is reached, so it has no unit row; the
;; command's absence of the smerge library is recorded in the header.

(test-end)
