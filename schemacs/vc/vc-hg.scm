(define-library (schemacs vc vc-hg)
  ;; A partial port of GNU Emacs's `lisp/vc/vc-hg.el`: the handful of
  ;; functions `project.el`'s VC-aware backend calls.
  ;;
  ;; Ported: `vc-hg-program`, `vc-hg-global-switches`,
  ;; `vc-hg--command-1`, `vc-hg-command`, `vc-hg-root`,
  ;; `vc-hg-responsible-p`, `vc-hg-find-ignore-file` and the backend
  ;; registrations. Everything else of vc-hg.el is the named gap the
  ;; partial VC port carries.

  (import
    (scheme base)
    (only (schemacs custom) define-custom)
    (only (schemacs vc vc)
          vc-find-root vc-do-command register-vc-backend-function!)
    (only (schemacs fileio) expand-file-name)
    (only (schemacs env) *process-environment*))

  (export
   *vc-hg-program* *vc-hg-global-switches*
   vc-hg--command-1 vc-hg-command vc-hg-root vc-hg-responsible-p
   vc-hg-find-ignore-file)

  (begin

    (define-custom *vc-hg-program* "hg"
      "Name of the Mercurial executable (excluding any arguments)."
      :version "22.1" :type 'string :group 'vc)

    (define-custom *vc-hg-global-switches* '()
      "Global switches to pass to any Hg command."
      :type '(choice (const :tag "None" nil)
                     (string :tag "Argument String")
                     (repeat :tag "Argument List" :value ("") string))
      :version "22.2" :group 'vc)

    (define (vc-hg--command-1 fun args flags)
      ;; Disable pager.
      (parameterize ((*process-environment*
                      (cons "HGPLAIN=1" (*process-environment*))))
        (let* ((base (append args
                             (list "--config" "ui.report_untrusted=0")))
               (gs (*vc-hg-global-switches*))
               (all (if (string? gs)
                        (append base (list gs) flags)
                        (append base (or gs '()) flags))))
          (apply fun all))))

    (define (vc-hg-command buffer okstatus file-or-list . flags)
      "A wrapper around `vc-do-command' for use in vc-hg.el."
      (vc-hg--command-1 vc-do-command
                        (list (or buffer "*vc*")
                              okstatus (*vc-hg-program*) file-or-list)
                        flags))

    (define (vc-hg-root file)
      "Return the root directory of the Mercurial repository for FILE."
      (vc-find-root file ".hg"))

    (define (vc-hg-responsible-p file)
      "Indicate whether Mercurial is responsible for FILE."
      (vc-hg-root file))

    (define (vc-hg-find-ignore-file file)
      "Return the root directory of the repository of FILE."
      (expand-file-name ".hgignore" (or (vc-hg-root file) "")))

    (register-vc-backend-function! 'Hg 'root vc-hg-root)
    (register-vc-backend-function! 'Hg 'responsible-p vc-hg-responsible-p)
    (register-vc-backend-function! 'Hg 'find-ignore-file
                                   vc-hg-find-ignore-file)

    ))
