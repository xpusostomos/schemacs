;; The assembly library's seam installation.
;;
;; GNU Magit crosses between its libraries with plain calls, because
;; Emacs has one obarray; here each crossing is a parameter in the lower
;; library, whose default signals, and the library above installs it.
;; Several were never installed even though the owning library is
;; ported - so `magit-commit-message-buffer', `magit-merge-in-progress-p'
;; and friends signalled "not ported" on real paths (and `magit-stage's
;; fallback died in its interactive specification on an unimported
;; `nconc').  `magit-all' is the `(require 'magit)' block, so it is where
;; every such parameter is filled; this walks the list, so one cannot
;; silently rot back to #f.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (schemacs font-lock) font-lock-keywords-alist)
 (only (schemacs external magit magit) magit-font-lock-keywords)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 ;; load the whole of Magit first: the assignments are its load effect
 (schemacs external magit magit-all)
 (only (schemacs external magit magit-apply)
       *magit-am-function* *magit-patch-apply-function*
       *magit-submodule-add-1-function*
       *magit-submodule-read-name-for-path-function*
       *magit-checkout-stage-function* *magit-checkout-read-stage-function*
       *smerge-functions*)
 (only (schemacs external magit magit-commit) magit-commit-message-buffer)
 (only (schemacs external magit magit-merge) magit-merge-in-progress-p)
 (only (schemacs external magit magit-push) magit-git-push)
 (only (schemacs external magit magit-status)
       magit-insert-head-branch-header)
 (only (schemacs external magit magit-files) magit--blob-cache-zap)
 (only (schemacs external magit magit-submodule)
       magit--insert-modules-overview)
 (only (schemacs external magit magit-extras)
       *magit--insert-modules-overview-function*)
 (only (schemacs external magit magit-diff)
       *magit-merge-in-progress-p-function* *magit--merge-range-function*
       *magit-commit-message-buffer-function*
       *magit-commit-diff--show-function* *smerge-start-session-function*)
 (only (schemacs external magit magit-git)
       *magit-current-blame-chunk-function*)
 (only (schemacs external magit magit-log)
       *magit-insert-head-branch-header-function*
       *magit-insert-upstream-branch-header-function*
       *magit-rebase--get-state-lines-function*)
 (only (schemacs external magit magit-mode) *magit--blob-cache-zap*)
 (only (schemacs external magit magit-merge)
       *magit-git-push-function* *magit-branch-unset-pushRemote-function*
       *magit-branch-maybe-delete-pr-remote-function*)
 (only (schemacs external magit magit-remote) *magit-git-fetch-function*)
 (only (schemacs external magit magit-sequence)
       *magit-commit-amend-assert-function*
       *magit--select-push-remote-function*
       *magit-branch-read-args-function*
       *magit-pull--pushbranch-description-function*)
 (only (schemacs external magit git-rebase) *magit-stash-apply-function*)
 (only (schemacs vc smerge-mode) smerge-begin-re))

(test-begin "schemacs_external_magit_all")

(test-equal "every seam magit-all fills is a procedure"
  (list #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t #t)
  (map (lambda (p) (and (procedure? p) #t))
       (list (*magit-stash-apply-function*)
             (*magit-commit-amend-assert-function*)
             (*magit--select-push-remote-function*)
             (*magit-branch-read-args-function*)
             (*magit-pull--pushbranch-description-function*)
             (*magit-git-push-function*)
             (*magit-branch-unset-pushRemote-function*)
             (*magit-branch-maybe-delete-pr-remote-function*)
             (*magit-git-fetch-function*)
             (*magit-merge-in-progress-p-function*)
             (*magit--merge-range-function*)
             (*magit-commit-message-buffer-function*)
             (*magit-commit-diff--show-function*)
             (*magit-insert-head-branch-header-function*)
             (*magit-insert-upstream-branch-header-function*)
             (*magit-rebase--get-state-lines-function*)
             (*magit-current-blame-chunk-function*)
             (*magit-submodule-add-1-function*)
             (*magit-submodule-read-name-for-path-function*)
             (*magit-checkout-stage-function*)
             (*magit-checkout-read-stage-function*)
             (*magit--blob-cache-zap*)
             (*magit-am-function*)
             (*magit-patch-apply-function*))))

(test-equal "the seams point at the functions, not just any procedure"
  (list #t #t #t #t #t #t)
  (list (eq? (*magit-commit-message-buffer-function*)
             magit-commit-message-buffer)
        (eq? (*magit-merge-in-progress-p-function*)
             magit-merge-in-progress-p)
        (eq? (*magit-git-push-function*) magit-git-push)
        (eq? (*magit-insert-head-branch-header-function*)
             magit-insert-head-branch-header)
        (eq? (*magit--blob-cache-zap*) magit--blob-cache-zap)
        (eq? (*magit--insert-modules-overview-function*)
             magit--insert-modules-overview)))

(test-assert "the smerge seam and its registry are filled"
  (and (procedure? (*smerge-start-session-function*))
       (equal? (cdr (assq 'smerge-begin-re (*smerge-functions*)))
               smerge-begin-re)
       (procedure? (cdr (assq 'smerge-match-conflict
                              (*smerge-functions*))))
       (procedure? (cdr (assq 'smerge-keep-current
                              (*smerge-functions*))))
       #t))

;; `magit.el:578''s registration with `emacs-lisp-mode' comes with the
;; MODE arm of `font-lock-add-keywords'.
(test-assert "magit-font-lock-keywords is registered for emacs-lisp-mode"
  (let ((cell (assq 'emacs-lisp-mode font-lock-keywords-alist)))
    (and cell
         (member magit-font-lock-keywords (map car (cdr cell)))
         #t)))

(test-end "schemacs_external_magit_all")