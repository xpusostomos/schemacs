;; Tests for `(schemacs eshell em-elecslash)': GNU Emacs's
;; `lisp/eshell/em-elecslash.el'.  Expectations are Emacs 31.1's answers.
;;
;; The remote arm is inert here because `file-remote-p' always answers
;; #f until TRAMP is ported; the local arm (slash always inserted back
;; unchanged) and the module initializer are what can be exercised.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer) current-buffer local-variable-p
              buffer-local-value hook-value)
        (only (schemacs editfns) insert point goto-char buffer-string)
        (only (schemacs cmds) *post-self-insert-hook*)
        (only (schemacs eshell em-elecslash)
              eshell-elecslash-initialize eshell-electric-forward-slash))

(test-begin "schemacs_eshell_em_elecslash")

(test-equal "initialize adds the function locally to post-self-insert-hook"
  '(#t #t #t)
  (with-temp-buffer
    (eshell-elecslash-initialize)
    (list (if (memq eshell-electric-forward-slash
                    (hook-value *post-self-insert-hook*))
              #t #f)
          (if (local-variable-p *post-self-insert-hook* (current-buffer))
              #t #f)
          (eq? eshell-electric-forward-slash
               (car (buffer-local-value (current-buffer)
                                        *post-self-insert-hook* '()))))))

(test-equal "initialize is idempotent"
  1
  (with-temp-buffer
    (eshell-elecslash-initialize)
    (eshell-elecslash-initialize)
    (let loop ((rest (buffer-local-value (current-buffer)
                                         *post-self-insert-hook* '()))
               (n 0))
      (cond ((null? rest) n)
            ((eq? (car rest) eshell-electric-forward-slash) (loop (cdr rest) (+ n 1)))
            (else (loop (cdr rest) n))))))

(test-equal "local slash after a space stays a single slash"
  (list "ls /" 5)
  (with-temp-buffer
    (insert "ls /")
    (eshell-electric-forward-slash)
    (list (buffer-string) (point))))

(test-equal "local tilde slash stays ~/"
  (list "ls ~/" 6)
  (with-temp-buffer
    (insert "ls ~/")
    (eshell-electric-forward-slash)
    (list (buffer-string) (point))))

(test-equal "no slash before point: nothing happens"
  (list "ls a" 5)
  (with-temp-buffer
    (insert "ls a")
    (eshell-electric-forward-slash)
    (list (buffer-string) (point))))

(test-equal "mid-argument slash stays in place"
  (list "ls /foo" 5)
  (with-temp-buffer
    (insert "ls /foo")
    (goto-char 5)
    (eshell-electric-forward-slash)
    (list (buffer-string) (point))))

(test-end)
