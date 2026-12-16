;; Tests for `(schemacs net trampver)' - GNU Emacs's `lisp/net/trampver.el'.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs env) *process-environment*)
        (only (schemacs cus-edit) customize-package-emacs-version-alist)
        (only (schemacs net trampver)
              tramp-version tramp-bug-report-address
              tramp-repository-branch tramp-repository-version
              tramp-inside-emacs))

(test-begin "schemacs_net_trampver")

(test-equal "version constants"
  '("2.9.0-pre" "tramp-devel@gnu.org")
  (list tramp-version tramp-bug-report-address))

(test-assert "repository branch is a string or nil"
  (or (not tramp-repository-branch)
      (string? tramp-repository-branch)))

(test-assert "repository version is a string or nil"
  (or (not tramp-repository-version)
      (string? tramp-repository-version)))

(test-equal "inside-emacs appends the tramp version"
  "31.1,comint,tramp:2.9.0-pre"
  (parameterize ((*process-environment* (list "INSIDE_EMACS=31.1,comint")))
    (tramp-inside-emacs)))

(test-equal "inside-emacs removes an existing duplicate entry"
  "31.1,tramp:2.9.0-pre"
  (parameterize ((*process-environment*
                  (list "INSIDE_EMACS=31.1,tramp:2.9.0-pre")))
    (tramp-inside-emacs)))

(test-assert "the Tramp package version table is registered"
  (and (assq 'Tramp customize-package-emacs-version-alist)
       (assoc "2.8.3.31.2"
              (cdr (assq 'Tramp customize-package-emacs-version-alist)))))

(test-end "schemacs_net_trampver")
