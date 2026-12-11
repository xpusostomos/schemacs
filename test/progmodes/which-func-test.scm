;; Tests for `(schemacs progmodes which-func)'. Every expectation was
;; measured on Emacs 31.1 first:
;;
;;   a buffer "aaa\nbbb\nccc" with imenu--index-alist
;;   (("aaa" . 1) ("bbb" . 5) ("ccc" . 9)) answers
;;     point 2 -> "aaa", 6 -> "bbb", 10 -> "ccc", 13 -> "ccc"
;;   which-func-unknown -> "n/a"
;;
;; and with the mode on, which-func-table holding "foo" for the
;; selected window, the buffer's which-func-mode and
;; which-func--use-mode-line set, `format-mode-line` of
;; `mode-line-misc-info` is "[foo] " (and "[n/a] " with an empty table).
;;-------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-equal test-assert test-begin test-end)
 (only (oop goops) make)
 (prefix (only (schemacs test-display) <test-display>) stub:)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame)
       *current-frame* *default-frame-alist* new-frame selected-window
       set-window-buffer!)
 (only (schemacs buffer)
       *current-buffer* allocate-buffer with-current-buffer current-buffer
       set-buffer-local-value! buffer-local-value get-buffer-create)
 (only (schemacs editfns) insert goto-char)
 (only (schemacs fns) puthash substring-no-properties)
 (only (schemacs imenu) set!imenu--index-alist imenu--index-alist
       set!imenu-create-index-function)
 (only (schemacs xdisp) format-mode-line *mode-line-misc-info*)
 (only (schemacs core timer) timerp)
 (only (schemacs progmodes which-func)
       which-function which-func-unknown which-func-table
       which-function-mode which-func-ff-hook which-func-update-timer))

(define d (make stub:<test-display>))
(current-display d)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 24 80))

(test-begin "schemacs_progmodes_which_func")

(test-equal "which-func-unknown" "n/a" which-func-unknown)

(parameterize ((*current-frame* frame) (*current-buffer* #f))
  (set-window-buffer! (selected-window) ed)
  (with-current-buffer ed
    (insert "aaa\nbbb\nccc")
    (set!imenu--index-alist
     (list (cons "aaa" 1) (cons "bbb" 5) (cons "ccc" 9)))
    (test-equal "which-function finds the nearest preceding imenu entry"
      '(("aaa" . 2) ("bbb" . 6) ("ccc" . 10) ("ccc" . 13))
      (map (lambda (p) (goto-char p) (cons (which-function) p))
           '(2 6 10 13)))))

;; The mode line half: the construct which-func adds to
;; `mode-line-misc-info`, rendered by `format-mode-line`.
(test-assert "the which-func entry is in mode-line-misc-info at load"
  (and (assq 'which-function-mode (*mode-line-misc-info*)) #t))

(parameterize ((*current-frame* frame) (*current-buffer* #f))
  (set-window-buffer! (selected-window) ed)
  (with-current-buffer ed
    (which-function-mode 1)
    (test-assert "enabling the mode arms the idle timer"
      (timerp which-func-update-timer))
    (set-buffer-local-value! (current-buffer) 'which-func-mode #t)
    (set-buffer-local-value! (current-buffer) 'which-func--use-mode-line #t)
    (puthash (selected-window) "foo" which-func-table)
    (test-equal "the mode line shows the current function"
      "[foo] " (substring-no-properties (format-mode-line 'mode-line-misc-info)))
    (puthash (selected-window) #f which-func-table)
    (test-equal "and `n/a` when it is unknown"
      "[n/a] " (substring-no-properties (format-mode-line 'mode-line-misc-info)))
    (which-function-mode -1)
    (test-assert "disabling it cancels the timer"
      (not (timerp which-func-update-timer)))))

;; `which-func-ff-hook` builds the index through the buffer's
;; `imenu-create-index-function`.
(parameterize ((*current-frame* frame) (*current-buffer* #f))
  (set-window-buffer! (selected-window) ed)
  (with-current-buffer ed
    (set!imenu--index-alist #f)
    (set!imenu-create-index-function
     (lambda () (list (cons "zzz" 1))))
    (set-buffer-local-value! (current-buffer) 'which-func-mode #t)
    (set-buffer-local-value! (current-buffer) 'buffer-saved-size -1)
    (which-function-mode 1)
    (which-func-ff-hook)
    (test-equal "the hook builds imenu--index-alist"
      '(("zzz" . 1)) (imenu--index-alist))
    (which-function-mode -1)))

(test-end "schemacs_progmodes_which_func")
