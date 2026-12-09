;; Tests for `(schemacs external magit magit-all)': importing the
;; assembly registers the commands `magit.el`'s require block would
;; load, and installs the process seams magit.scm's shell commands use.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs command) command-record-named)
 (only (schemacs external magit magit-base) *magit-start-process-function*)
 (only (schemacs external magit magit-git) *magit-process-buffer-function*)
 (schemacs external magit magit-all))

(test-begin "schemacs_external_magit_magit_all")

(test-assert "the status, dispatch and file-dispatch commands load"
  (and (command-record-named "magit-status")
       (command-record-named "magit-dispatch")
       (command-record-named "magit-file-dispatch")
       #t))

(test-assert "the command libraries' prefixes load"
  (and (command-record-named "magit-tag")
       (command-record-named "magit-submodule")
       (command-record-named "magit-patch")
       (command-record-named "magit-subtree")
       (command-record-named "magit-sparse-checkout")
       (command-record-named "magit-rebase")
       (command-record-named "magit-wip-commit")
       (command-record-named "magit-git-mergetool")
       #t))

(test-assert "the process seams are installed"
  (and (procedure? (*magit-start-process-function*))
       (procedure? (*magit-process-buffer-function*))
       #t))

(test-end "schemacs_external_magit_magit_all")
