(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs buffer) allocate-buffer *current-buffer* with-current-buffer
       current-buffer make-overlay overlay-put overlay-get
       set-buffer-local-value! buffer-local-value hook-value)
 (only (schemacs editfns) insert goto-char)
 (only (schemacs frame) *current-frame* *echo-area-buffer* new-frame)
 (only (schemacs reveal)
       *reveal-auto-hide* reveal-post-command reveal-open-spots
       reveal-hide-revealed reveal-mode global-reveal-mode)
 (only (schemacs frame) *post-command-hook*)
 )

;; Tests for `(schemacs reveal)' - `lisp/reveal.el'. Measured against
;; GNU Emacs's behaviour for the same overlays: a fully hidden overlay
;; (invisible value whose spec entry has no ellipsis) is *not* opened by
;; reveal mode - the C's `(or ellipsis disp)` test - while one whose
;; spec entry is `(VALUE . t)` (invisible with ellipsis) is.

(define (with-reveal-buffer thunk)
  (let ((b (allocate-buffer)))
    (let ((frame (new-frame b 24 80)))
      (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                     (*current-buffer* b))
        (with-current-buffer b
          (insert "abcdef\nghij\n")
          (thunk))))))

(define (make-hidden-overlay spec)
  (let ((o (make-overlay 2 4)))
    (overlay-put o 'invisible 'foo)
    (set-buffer-local-value! (current-buffer) 'buffer-invisibility-spec spec)
    o))

(test-begin "schemacs_reveal")

(test-equal "reveal opens an ellipsis-hidden overlay at point"
  (list #f 1)
  (with-reveal-buffer
   (lambda ()
     (let ((o (make-hidden-overlay '((foo . t)))))
       (goto-char 2)
       (reveal-post-command)
       (list (overlay-get o 'invisible) (length (reveal-open-spots)))))))

(test-equal "a fully hidden overlay is left alone"
  'foo
  (with-reveal-buffer
   (lambda ()
     (let ((o (make-hidden-overlay '(foo))))
       (goto-char 2)
       (reveal-post-command)
       (overlay-get o 'invisible)))))

(test-equal "leaving the text closes the revealed overlay"
  (list 'foo 0)
  (with-reveal-buffer
   (lambda ()
     (let ((o (make-hidden-overlay '((foo . t)))))
       (goto-char 2)
       (reveal-post-command)
       (goto-char 9)
       (reveal-post-command)
       (list (overlay-get o 'invisible) (length (reveal-open-spots)))))))

(test-equal "reveal-auto-hide nil leaves it open"
  #f
  (with-reveal-buffer
   (lambda ()
     (let ((o (make-hidden-overlay '((foo . t)))))
       (parameterize ((*reveal-auto-hide* #f))
         (goto-char 2)
         (reveal-post-command)
         (goto-char 9)
         (reveal-post-command))
       (overlay-get o 'invisible)))))

(test-equal "reveal-hide-revealed hides text not under point"
  'foo
  (with-reveal-buffer
   (lambda ()
     (let ((o (make-hidden-overlay '((foo . t)))))
       (parameterize ((*reveal-auto-hide* #f))
         (goto-char 2)
         (reveal-post-command)
         (goto-char 9)
         ;; The first call only records the buffer's tick (Emacs's
         ;; `reveal-close-old-overlays' refuses to close on the command
         ;; whose tick differs from the last one recorded); the second
         ;; does the hiding.
         (reveal-hide-revealed)
         (reveal-hide-revealed))
       (overlay-get o 'invisible)))))
(test-end "schemacs_reveal")


(test-begin "schemacs_reveal_mode")
(with-reveal-buffer
 (lambda ()
   (reveal-mode 1)
   (test-assert "enabling reveal-mode adds its post-command function locally"
     (memq reveal-post-command (hook-value *post-command-hook*)))
   (reveal-mode -1)
   (test-assert "disabling it removes the function"
     (not (memq reveal-post-command (hook-value *post-command-hook*))))))
(with-reveal-buffer
 (lambda ()
   (global-reveal-mode 1)
   (test-assert "global-reveal-mode adds the function globally"
     (memq reveal-post-command (hook-value *post-command-hook*)))
   (global-reveal-mode -1)
   (test-assert "and removes it"
     (not (memq reveal-post-command (hook-value *post-command-hook*))))))
(test-end "schemacs_reveal_mode")
