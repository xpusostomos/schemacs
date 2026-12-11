;; Tests for `(schemacs hl-line)'.
;;
;; GNU Emacs's numbers, measured with
;;   (with-temp-buffer (insert "abc\ndef\nghi") (goto-char 6)
;;     (hl-line-mode 1) ...)
;; - the overlay covers the line including its newline, and moves with
;; `hl-line-highlight'.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs buffer) allocate-buffer current-buffer with-current-buffer
       buffer-local-value set-buffer-local-value! overlayp overlay-start
       overlay-end)
 (only (schemacs editfns) insert goto-char point forward-line)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs hl-line) hl-line-mode hl-line-mode-variable hl-line-highlight
       hl-line-unhighlight hl-line-overlay global-hl-line-mode
       global-hl-line-mode-variable global-hl-line-highlight
       global-hl-line-overlay hl-line-move)
)

(test-begin "schemacs_editor_hl_line")

(let ((b (allocate-buffer)))
  (with-current-buffer b
    (insert "abc\ndef\nghi")
    (goto-char 6)
    (hl-line-mode 1)
    (test-assert "enable creates the overlay"
      (and (hl-line-mode-variable)
           (overlayp (hl-line-overlay))))
    (test-equal "the overlay covers the current line"
      '(5 9)
      (list (overlay-start (hl-line-overlay))
            (overlay-end (hl-line-overlay))))
    (forward-line 1)
    (hl-line-highlight)
    (test-equal "it follows point's line"
      '(9 12)
      (list (overlay-start (hl-line-overlay))
            (overlay-end (hl-line-overlay))))
    (hl-line-mode -1)
    (test-assert "disabling deletes it"
      (and (not (hl-line-mode-variable))
           (not (hl-line-overlay))))))

(let ((b (allocate-buffer)))
  (with-current-buffer b
    (insert "one\ntwo")
    (goto-char 1)
    (hl-line-mode 1)
    (test-equal "the first line runs to the second's beginning"
      '(1 5)
      (list (overlay-start (hl-line-overlay))
            (overlay-end (hl-line-overlay))))
    (hl-line-mode -1)))

(define %display (make <test-display>))
(define %frame (new-frame (allocate-buffer) 24 80))
(let ((b (allocate-buffer)))
 (parameterize ((current-display %display) (*current-frame* %frame)
                (*frame-list* (list %frame)) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) b)
  (with-current-buffer b
    (insert "alpha\nbeta")
    (goto-char 8)
    (global-hl-line-mode 1)
    (global-hl-line-highlight)
    (test-assert "the global mode makes its own overlay"
      (and (global-hl-line-mode-variable)
           (overlayp (global-hl-line-overlay))))
    (test-equal "the global overlay covers the line"
      '(7 11)
      (list (overlay-start (global-hl-line-overlay))
            (overlay-end (global-hl-line-overlay))))
    (global-hl-line-mode -1)
    (test-assert "disabling the global mode"
      (not (global-hl-line-mode-variable))))))

(test-end "schemacs_editor_hl_line")
