;; Tests for the scratch-buffer evaluation commands - the C-j of
;; `lisp-interaction-mode' (`elisp-mode.el:1765',
;; `eval-print-last-sexp' at `:1859') and the keys of its map. The
;; evaluator is Scheme (the tree's standing departure), so the code
;; typed is Scheme.
;;----------------------------------------------------------------------

(import
 (scheme base)
 (scheme write)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame)
       *current-frame* *frame-list* *current-buffer* *default-frame-alist*
       new-frame)
 (only (schemacs buffer) allocate-buffer erase-buffer)
 (only (schemacs editfns)
       buffer-string insert goto-char point-max point-min)
 (only (schemacs command) command-record-named)
 (only (schemacs keymap) lookup-key)
 (only (schemacs character) kbd)
 (only (schemacs progmodes elisp-mode)
       eval-print-last-sexp eval-defun eval-last-sexp
       elisp-eval-region-or-buffer
       lisp-interaction-mode-map emacs-lisp-mode-map))

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 24 80))

(define (in-buffer thunk)
  (parameterize ((*current-frame* frame)
                 (*frame-list* (list frame))
                 (*current-buffer* ed))
    ;; Each test starts from an empty buffer.
    (erase-buffer)
    (thunk)))

(test-begin "schemacs_elisp_eval")

;; `C-j' is `eval-print-last-sexp' in `lisp-interaction-mode-map', and
;; `C-M-x', `C-M-q' and `C-c C-e' are the map's other evaluators;
;; `emacs-lisp-mode-map` carries the same three (`elisp-mode.el:50`).
(test-equal '(#t #t #t #t #t #t #t)
  (list (eq? (lookup-key lisp-interaction-mode-map (kbd "C-j"))
             eval-print-last-sexp)
        (eq? (lookup-key lisp-interaction-mode-map (kbd "C-M-x"))
             eval-defun)
        (eq? (lookup-key lisp-interaction-mode-map (kbd "C-M-q"))
             'indent-pp-sexp)
        (eq? (lookup-key lisp-interaction-mode-map (kbd "C-c C-e"))
             elisp-eval-region-or-buffer)
        (eq? (lookup-key emacs-lisp-mode-map (kbd "C-M-x")) eval-defun)
        (eq? (lookup-key emacs-lisp-mode-map (kbd "C-M-q"))
             'indent-pp-sexp)
        (eq? (lookup-key emacs-lisp-mode-map (kbd "C-c C-e"))
             elisp-eval-region-or-buffer)))

;; `eval-print-last-sexp' inserts the value after the sexp, between two
;; newlines: Emacs's `(terpri) (eval-last-sexp (or arg t)) (terpri)'.
(test-equal "(+ 1 2)\n3\n"
  (in-buffer
   (lambda ()
     (goto-char (point-min))
     (insert "(+ 1 2)")
     (eval-print-last-sexp)
     (buffer-string))))

;; A false value prints as Emacs's nil, not as Scheme's `#f'.
(test-equal "(and #f 1)\nnil\n"
  (in-buffer
   (lambda ()
     (goto-char (point-min))
     (insert "(and #f 1)")
     (eval-print-last-sexp)
     (buffer-string))))

;; With a prefix of 0 there is no truncation and the integer formats are
;; added, as `eval-expression-print-format' does for `C-u 0'.
(test-equal "65\n65 (#o101, #x41, ?A)\n"
  (in-buffer
   (lambda ()
     (goto-char (point-min))
     (insert "65")
     (eval-print-last-sexp 0)
     (buffer-string))))

;; `C-x C-e' echoes instead of inserting (`eval-last-sexp' with no
;; argument), leaving the buffer alone.
(test-equal "(+ 1 2)"
  (in-buffer
   (lambda ()
     (goto-char (point-min))
     (insert "(+ 1 2)")
     (eval-last-sexp #f)
     (buffer-string))))

;; `elisp-eval-region-or-buffer' evaluates the whole buffer with no
;; region: the form runs in this module.
(test-equal 42
  (in-buffer
   (lambda ()
     (goto-char (point-min))
     (insert "(+ 40 2)")
     (elisp-eval-region-or-buffer)
     42)))

;; The mode-map's `indent-pp-sexp' is a symbol with an autoload entry,
;; because `elisp-mode' cannot import `(schemacs core pp)'.
(test-assert (command-record-named "indent-pp-sexp"))

(test-end "schemacs_elisp_eval")
