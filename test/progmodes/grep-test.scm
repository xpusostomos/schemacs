;; Tests for `(schemacs progmodes grep)': GNU Emacs's
;; `lisp/progmodes/grep.el' - the grep mode and compilation integration.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) resolve-module module-ref)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs keymap) keymap-parent)
        (only (schemacs buffer)
              major-mode mode-name buffer-modified-p set-buffer-modified-p
              set-buffer-local-value! buffer-local-value local-variable-p
              current-buffer)
        (only (schemacs progmodes compile)
              compilation-buffer-name compilation-error-regexp-alist
              compilation-error-face compilation-process-setup-function
              compilation-mode-line-errors)
        (only (schemacs progmodes grep)
              grep-mode grep-mode-map grep-mode-line-matches grep-regexp-alist
              grep-hit-face grep-process-setup grep-exit-message
              grep-compilation-transform-finished-rules))

(test-begin "schemacs_progmodes_grep")

(test-equal "grep-mode sets the mode and its mode name"
  '(grep-mode "Grep")
  (with-temp-buffer
    (grep-mode)
    (list (major-mode) (mode-name))))

(test-equal "compilation-start names a grep-mode buffer *grep*"
  "*grep*"
  (with-temp-buffer
    (compilation-buffer-name "grep" 'grep-mode #f)))

(test-equal "grep-mode installs its compilation integration"
  (list #t #t #t #t #t #t #t)
  (with-temp-buffer
    (grep-mode)
    (list (eq? (compilation-error-regexp-alist) grep-regexp-alist)
          (local-variable-p 'compilation-error-face (current-buffer))
          (eq? (buffer-local-value (current-buffer) 'compilation-error-face #f)
               grep-hit-face)
          (local-variable-p 'compilation-process-setup-function
                            (current-buffer))
          (eq? (buffer-local-value (current-buffer)
                                   'compilation-process-setup-function #f)
               grep-process-setup)
          (local-variable-p 'compilation-mode-line-errors (current-buffer))
          (eq? (buffer-local-value (current-buffer)
                                   'compilation-mode-line-errors #f)
               grep-mode-line-matches))))

(test-assert "grep-mode-map inherits the compilation minor mode map"
  (eq? (keymap-parent grep-mode-map)
       (let ((km (resolve-module '(schemacs progmodes compile))))
         (module-ref km 'compilation-minor-mode-map))))

(test-equal "grep-exit-message reports found and not found"
  '(("finished with 2 matches found\n" . "matched")
    ("finished with no matches found\n" . "no match"))
  (with-temp-buffer
    (set-buffer-modified-p #t)
    (set-buffer-local-value! (current-buffer) 'grep-num-matches-found 2)
    (let ((found (grep-exit-message 'exit 0 "finished\n")))
      (set-buffer-modified-p #f)
      (list found (grep-exit-message 'exit 1 "finished\n")))))

(test-end "schemacs_progmodes_grep")
