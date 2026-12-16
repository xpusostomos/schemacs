(define-library (schemacs progmodes xref)
  ;; GNU Emacs's `lisp/progmodes/xref.el` is **not ported**. Only the
  ;; pure helper `xref--find-ignores-arguments` that `project.el`'s
  ;; default file lister calls is carried here, in its Emacs home.
  ;;
  ;; The rest of xref.el - `xref-matches-in-files`,
  ;; `xref-matches-in-directory`, `xref-show-xrefs`, the xref buffer
  ;; and all its commands - is the named gap. `project.el` reaches the
  ;; two it calls through seam parameters until that library lands.
  ;;
  ;; The helper is xref.el's own (`xref.el:2375`) with its one
  ;; `cl-assert` written as a plain guard.

  (import
    (scheme base)
    (only (schemacs subr) shell-quote-argument string-prefix-p)
    (only (schemacs fns) mapconcat concat)
    (only (schemacs search) string-match string-match-p replace-match)
    (only (schemacs fileio) file-name-as-directory))

  (export xref--find-ignores-arguments)

  (begin

    (define (xref--find-ignores-arguments ignores dir)
      "Convert IGNORES and DIR to a list of arguments for `find'.
IGNORES is a list of glob patterns. DIR is an absolute
directory, used as the root of the ignore globs."
      (unless (not (string-match-p "\\`~" dir))
        (error "Invalid directory: ~a" dir))
      (if (not ignores)
          ""
          (let ((dir (file-name-as-directory dir)))
            (concat
             (shell-quote-argument "(")
             " -path "
             (mapconcat
              (lambda (ignore)
                (when (string-match-p "/\\'" ignore)
                  (set! ignore (concat ignore "*")))
                (shell-quote-argument
                 (if (string-match "\\`\\./" ignore)
                     (replace-match dir #t #t ignore)
                     (if (string-prefix-p "*" ignore)
                         ignore
                         (concat "*/" ignore)))))
              ignores
              " -o -path ")
             " "
             (shell-quote-argument ")")
             " -prune -o "))))))
