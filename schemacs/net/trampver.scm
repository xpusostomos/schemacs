(define-library (schemacs net trampver)
  ;; GNU Emacs's `lisp/net/trampver.el' (`trampver.el:1-121'): the Tramp
  ;; version constants and repository probes.
  ;;
  ;; Named departures:
  ;;   * `source-directory` and the `emacs-repository-get-*` probes are
  ;;     this tree's (`(schemacs version)` and `(schemacs lread)`), where
  ;;     `trampver.el` relies on the C build-time value and version.el.
  ;;   * `(locate-library "tramp")` falls back to `"schemacs/net/tramp"`:
  ;;     Emacs's flat load path puts `net/` on the path, this tree's
  ;;     `locate-library` searches library module names.
  ;;   * `(emacs-version)` in the version check is the `emacs-version`
  ;;     value here: the `emacs-version` command is not ported (version.scm
  ;;     explains why).
  ;;   * The `(provide 'trampver)` and the `tramp-unload-hook` entry are
  ;;     not carried: Guile modules provide themselves, and
  ;;     `unload-feature` is not ported.
  ;;   * `customize-package-emacs-version-alist` is updated through
  ;;     cus-edit's setter: this tree has no `add-to-list` over a symbol
  ;;     cell.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (schemacs version)
          emacs-version source-directory
          emacs-repository-get-branch emacs-repository-get-version)
    (only (schemacs lread) source-directory)
    (only (schemacs fns) string-equal string-version-lessp concat)
    (only (schemacs subr)
          ignore-errors string-replace replace-regexp-in-string)
    (only (schemacs editfns) format *inhibit-message*)
    (only (schemacs eval) debug-on-error)
    (only (schemacs files)
          locate-dominating-file locate-library executable-find)
    (only (schemacs fileio) file-directory-p)
    (only (schemacs env) getenv)
    (only (schemacs cus-edit)
          customize-package-emacs-version-alist
          set!customize-package-emacs-version-alist))

  (export tramp-version tramp-bug-report-address
          tramp-repository-branch tramp-repository-version
          tramp-inside-emacs)

  (begin

    (define tramp-version "2.9.0-pre")
    ;; ^ `trampver.el:40': "This version of Tramp."

    (define tramp-bug-report-address "tramp-devel@gnu.org")
    ;; ^ `trampver.el:44': "Email address to send bug reports to."

    (define (%tramp-locate-source)
      ;; `(locate-library "tramp")' (`trampver.el:51') for this tree's
      ;; load path: a library is a module path in `(schemacs net)'.
      ;;--------------------------------------------------------------
      (or (locate-library "tramp")
          (locate-library "schemacs/net/tramp")))

    (define tramp-repository-branch
      ;; `trampver.el:47-56'.
      (ignore-errors
        (parameterize ((*inhibit-message* #t) (debug-on-error #f))
          (let* ((lib (%tramp-locate-source))
                 (dir (or (and lib (locate-dominating-file lib ".git"))
                          source-directory)))
            (and (string? dir) (file-directory-p dir)
                 (executable-find "git")
                 (emacs-repository-get-branch dir))))))

    (define tramp-repository-version
      ;; `trampver.el:58-68'.
      (ignore-errors
        (parameterize ((*inhibit-message* #t) (debug-on-error #f))
          (let* ((lib (%tramp-locate-source))
                 (dir (or (and lib (locate-dominating-file lib ".git"))
                          source-directory)))
            (and (string? dir) (file-directory-p dir)
                 (executable-find "git")
                 (emacs-repository-get-version dir))))))

    ;; Check for Emacs version (`trampver.el:70-75'). The compatibility
    ;; condition is always true on this tree's Emacs 31.1, but the check
    ;; is carried as the C writes it.
    (let ((x (if (not (string-version-lessp emacs-version "29.1"))
                 "ok"
                 (format #f "Tramp 2.9.0-pre is not fit for ~a"
                         (replace-regexp-in-string "\n" "" emacs-version)))))
      (unless (string-equal "ok" x) (error "~a" x)))

    (define (tramp-inside-emacs)
      ;; GNU Emacs's `tramp-inside-emacs' (`trampver.el:77-85'):
      ;; "Version string provided by INSIDE_EMACS environment variable."
      ;;--------------------------------------------------------------
      (let ((version-string (concat ",tramp:" tramp-version)))
        (concat
         ;; "Remove duplicate entries."
         (string-replace
          version-string "" (or (getenv "INSIDE_EMACS") emacs-version))
         version-string)))

    ;; `trampver.el:92-118': the versions of Tramp integrated into Emacs,
    ;; recorded for Customize's package version lookup.
    (unless (assq 'Tramp customize-package-emacs-version-alist)
      (set!customize-package-emacs-version-alist
       (cons '(Tramp ("2.0.55" . "22.1") ("2.0.57" . "22.2") ("2.0.58-pre" . "22.3")
                     ("2.1.15" . "23.1") ("2.1.18-23.2" . "23.2")
                     ("2.1.20" . "23.3") ("2.1.21-pre" . "23.4")
                     ("2.2.3-24.1" . "24.1") ("2.2.3-24.1" . "24.2")
                     ("2.2.6-24.3" . "24.3") ("2.2.9-24.4" . "24.4")
                     ("2.2.11-24.5" . "24.5") ("2.2.13.25.1" . "25.1")
                     ("2.2.13.25.2" . "25.2") ("2.2.13.25.2" . "25.3")
                     ("2.3.3" . "26.1") ("2.3.3.26.1" . "26.1")
                     ("2.3.5.26.2" . "26.2") ("2.3.5.26.3" . "26.3")
                     ("2.4.3.27.1" . "27.1") ("2.4.5.27.2" . "27.2")
                     ("2.5.2.28.1" . "28.1") ("2.5.3.28.2" . "28.2")
                     ("2.5.4" . "28.3") ("2.6.0.29.1" . "29.1")
                     ("2.6.2.29.2" . "29.2") ("2.6.3-pre" . "29.3")
                     ("2.6.3" . "29.4") ("2.7.1.30.1" . "30.1")
                     ("2.7.3.30.2" . "30.2") ("2.8.2.31.1" . "31.1")
                     ("2.8.3.31.2" . "31.2"))
             customize-package-emacs-version-alist)))

    ))
