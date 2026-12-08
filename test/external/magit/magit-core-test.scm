;; Tests for `(schemacs external magit magit-core)': the groups exist and
;; the entries Magit files into them are where Magit puts them.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-core))
 (only (schemacs symbol-props) get))

(define (member-of? group entry)
  (member entry (or (get group 'custom-group) '())))

(test-begin "schemacs_external_magit_core")

(test-equal "the top group's documentation is Magit's"
  "Controlling Git from Emacs."
  (get 'magit 'group-documentation))
(test-assert "magit-essentials belongs to magit"
             (member-of? 'magit '(magit-essentials custom-group)))
(test-assert "magit-section is filed into magit"
             (member-of? 'magit '(magit-section custom-group)))
(test-assert "git-commit is filed into magit-modes"
             (member-of? 'magit-modes '(git-commit custom-group)))
(test-assert "with-editor is filed into magit-process"
             (member-of? 'magit-process '(with-editor custom-group)))
(test-assert "auto-revert-check-vc-info is in magit-related"
             (member-of? 'magit-related
                         '(auto-revert-check-vc-info custom-variable)))
(test-assert "and in magit-auto-revert"
             (member-of? 'magit-auto-revert
                         '(auto-revert-check-vc-info custom-variable)))
(test-assert "diff-refine-added is a face of magit-faces"
             (member-of? 'magit-faces
                         '(diff-refine-added custom-face)))

(test-end "schemacs_external_magit_core")
