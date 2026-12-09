;; Tests for `(schemacs vc ediff-vers)': the version-control dispatch
;; `ediff-revision' and the revision merges go through, the loader, and
;; the RCS output buffer.
;;
;; Every expectation was measured on Emacs 31.1 with
;; `(require 'ediff)' in `emacs -Q --batch' first: the loader's three
;; answers (the feature symbol, its silent value, and the "not found"
;; error text), the output buffer's name, writability, directory and
;; emptiness, and the obsolete aliases existing.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-vers)
       ediff-rcs-get-output-buffer ediff-vers-register! ediff-keep-tmp-versions
       ediff-vc-revision-other-window ediff-vc-working-revision)
 (only (schemacs vc ediff) ediff-load-version-control
       *ediff-version-control-internal-functions*)
 (only (schemacs vc ediff-init) ediff-version-control-package)
 (only (schemacs buffer) current-buffer with-current-buffer buffer-name
       buffer-read-only? default-directory)
 (only (schemacs editfns) point-min point-max)
 (only (schemacs custom) custom-variable-p)
 (only (schemacs subr) error-message-string)
 (only (schemacs command) command-record-named))

(test-begin "schemacs_vc_ediff_vers")

;; The registry ediff-vers fills as it loads: the four internals
;; `ediff-revision' and the merges look up by the symbol Emacs interns.
(test-equal "the version-control internals are registered"
  '(ediff-vc-internal ediff-rcs-internal
    ediff-vc-merge-internal ediff-rcs-merge-internal)
  (map car (*ediff-version-control-internal-functions*)))

;; `ediff-load-version-control': the feature symbol for a package this
;; tree carries, the SILENT value for one it does not, and Emacs's
;; message without SILENT.
(ediff-version-control-package 'vc)
(test-equal "the loader answers the package it has"
  'vc
  (ediff-load-version-control #t))

(ediff-version-control-package 'foo)
(test-equal "a package not present answers SILENT"
  #t
  (ediff-load-version-control #t))

(test-equal "a package not present reports Emacs's message"
  "Version control package foo.el not found.  Use vc.el instead"
  (guard (e (else (error-message-string e)))
    (ediff-load-version-control #f)))

(ediff-version-control-package 'vc)

;; `ediff-rcs-get-output-buffer': the named buffer, writable, in the
;; file's directory, emptied.
(test-equal "the RCS output buffer is named, writable, in the file's directory"
  (list "vers-buf" #f "/tmp/versbuff/" #t)
  (let ((b (ediff-rcs-get-output-buffer "/tmp/versbuff/f.txt" "vers-buf")))
    (with-current-buffer b
      (list (buffer-name) (buffer-read-only? (current-buffer)) (default-directory)
            (= (point-min) (point-max))))))

;; `ediff-keep-tmp-versions' is a Custom variable (a parameter), and the
;; two obsolete aliases are commands (the stubs stand for vc.el's).
(test-assert "ediff-keep-tmp-versions is an option"
  (custom-variable-p 'ediff-keep-tmp-versions))

(test-equal "the two obsolete aliases are bound"
  '(#t #t)
  (list (procedure? ediff-vc-revision-other-window)
        (procedure? ediff-vc-working-revision)))

(test-end "schemacs_vc_ediff_vers")
