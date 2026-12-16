;; Tests for `(schemacs eshell em-smart)': GNU Emacs's `lisp/eshell/em-smart.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`), loading `em-smart`.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr) with-temp-buffer error-message-string
              add-hook remove-hook ignore)
        (only (schemacs buffer)
              current-buffer buffer-local-value local-variable-p hook-value
              mark-active)
        (only (schemacs editfns)
              insert point point-max goto-char point-marker)
        (only (schemacs textprop) add-text-properties)
        (only (schemacs cmds) self-insert-command)
        (only (schemacs simple) *this-command* backward-delete-char yank mark)
        (only (schemacs command) *last-command-event* current-prefix-arg)
        (only (schemacs frame) *pre-command-hook*)
        (only (schemacs window) *window-configuration-change-hook*)
        (only (schemacs scroll-bar) scroll-up)
        (only (schemacs insdel) *after-change-functions*)
        (only (schemacs eshell esh-mode)
              *eshell-non-interactive-p* eshell-mode-variable
              eshell-last-input-start set!eshell-last-input-start
              eshell-last-input-end set!eshell-last-input-end
              eshell-last-output-end set!eshell-last-output-end
              eshell-output-filter-functions eshell-input-filter-functions
              eshell-scroll-to-bottom-on-input
              eshell-scroll-to-bottom-on-output
              eshell-scroll-show-maximum-output
              set!eshell-scroll-to-bottom-on-output
              set!eshell-scroll-to-bottom-on-input
              set!eshell-scroll-show-maximum-output)
        (only (schemacs eshell esh-cmd)
              eshell-post-command-hook eshell-last-command-status
              set!eshell-last-command-status
              eshell-foreground-command set!eshell-foreground-command)
        (only (schemacs eshell em-smart)
              eshell-smart-load-hook eshell-smart-unload-hook
              *eshell-review-quick-commands*
              *eshell-smart-display-navigate-list*
              *eshell-smart-space-goes-to-end* *eshell-where-to-jump*
              eshell-smart-command-done set!eshell-smart-command-done
              eshell-smart-initialize eshell-smart-scroll-windows
              eshell-smart-display-setup eshell-disable-after-change
              eshell-smart-maybe-jump-to-end eshell-smart-scroll
              eshell-smart-goto-end eshell-smart-display-move
              em-smart-unload-hook))

(test-begin "schemacs_eshell_em_smart")

(test-equal "option defaults"
  (list '() 1 #f
        '(insert-parentheses
          mouse-yank-at-click mouse-yank-primary mouse-yank-secondary
          yank-pop yank-rectangle yank)
        #t 'begin)
  (list (hook-value eshell-smart-load-hook)
        (length (hook-value eshell-smart-unload-hook))
        (*eshell-review-quick-commands*)
        (*eshell-smart-display-navigate-list*)
        (*eshell-smart-space-goes-to-end*)
        (*eshell-where-to-jump*)))

;;------------------------------------------------------------------
;; Initialization installs the local options, variables and hooks.
;;------------------------------------------------------------------

(test-equal "eshell-smart-initialize sets local options, variable and hooks"
  (list #f #f #t #t #t #t #t #t #t #t #t #t)
  (with-temp-buffer
    (parameterize ((*eshell-non-interactive-p* #f))
      (eshell-smart-initialize))
    (list (eshell-scroll-to-bottom-on-output)
          (eshell-scroll-to-bottom-on-input)
          (eshell-scroll-show-maximum-output)
          (if (local-variable-p 'eshell-scroll-to-bottom-on-output
                                (current-buffer)) #t #f)
          (if (local-variable-p 'eshell-smart-command-done
                                (current-buffer)) #t #f)
          (if (memq eshell-smart-scroll
                    (hook-value *window-configuration-change-hook*)) #t #f)
          (if (memq eshell-smart-scroll-windows
                    (hook-value eshell-output-filter-functions)) #t #f)
          (if (memq eshell-disable-after-change
                    (hook-value *after-change-functions*)) #t #f)
          (if (memq eshell-smart-display-setup
                    (hook-value eshell-input-filter-functions)) #t #f)
          (if (memq eshell-smart-maybe-jump-to-end
                    (hook-value eshell-post-command-hook)) #t #f)
          (= (length (buffer-local-value (current-buffer)
                                         eshell-post-command-hook))
             3)
          (if (= 3 (length (buffer-local-value (current-buffer)
                                               eshell-post-command-hook)))
              #t #f))))

(test-equal "eshell-smart-initialize does nothing when non-interactive"
  (list #f #f)
  (with-temp-buffer
    (parameterize ((*eshell-non-interactive-p* #t))
      (eshell-smart-initialize))
    (list (local-variable-p 'eshell-scroll-to-bottom-on-output
                            (current-buffer))
          (local-variable-p 'eshell-smart-command-done
                            (current-buffer)))))

;;------------------------------------------------------------------
;; Display setup, after-change disabling, and jumping to end.
;;------------------------------------------------------------------

(define (setup-buffer wtj)
  (with-temp-buffer
    (insert "abcdefghij")
    (goto-char 1)
    (set!eshell-last-input-start (point-marker))
    (goto-char 6)
    (set!eshell-last-input-end (point-marker))
    (set!eshell-last-output-end (point-marker))
    (add-text-properties 1 4 '(arg-end #t))
    (parameterize ((*eshell-where-to-jump* wtj))
      (eshell-smart-display-setup))
    (list (point)
          (eshell-smart-command-done)
          (if (memq eshell-smart-display-move
                    (hook-value *pre-command-hook*)) #t #f))))

(test-equal "eshell-smart-display-setup jumps by eshell-where-to-jump"
  (list '(1 #f #t) '(5 #f #t) '(5 #f #t))
  (list (setup-buffer 'begin) (setup-buffer 'after) (setup-buffer 'end)))

(test-equal "eshell-smart-display-setup rejects an invalid value"
  "Invalid value for `eshell-where-to-jump'"
  (guard (e (else (error-message-string e)))
    (setup-buffer 'bogus)))

(test-equal "eshell-disable-after-change removes the hook and clears the flag"
  (list #f #f)
  (with-temp-buffer
    (add-hook *pre-command-hook* eshell-smart-display-move #f #t)
    (set!eshell-smart-command-done #t)
    (eshell-disable-after-change 1 2 0)
    (list (eshell-smart-command-done)
          (if (memq eshell-smart-display-move
                    (hook-value *pre-command-hook*)) #t #f))))

(test-equal "eshell-smart-goto-end moves to point-max without pushing a mark"
  (list 4 #f)
  (with-temp-buffer
    (insert "abc")
    (goto-char 1)
    (eshell-smart-goto-end)
    (list (point) (mark #t))))

;;------------------------------------------------------------------
;; Jumping to the end after a successful quick command.
;;------------------------------------------------------------------

(define (jump-buffer status input-end output-end pt)
  (with-temp-buffer
    (insert "abcdefghij")
    (goto-char 1)
    (set!eshell-last-input-start (point-marker))
    (goto-char input-end)
    (set!eshell-last-input-end (point-marker))
    (goto-char output-end)
    (set!eshell-last-output-end (point-marker))
    (set!eshell-last-command-status status)
    (parameterize ((*eshell-review-quick-commands* #f))
      (add-hook *pre-command-hook* eshell-smart-display-move #f #t)
      (goto-char pt)
      (eshell-smart-maybe-jump-to-end)
      (list (point)
            (if (memq eshell-smart-display-move
                      (hook-value *pre-command-hook*)) #t #f)))))

(test-equal "a successful quick command jumps to the end"
  (list (list 11 #f) (list 2 #t))
  (list (jump-buffer 0 6 6 2)
        (jump-buffer 1 6 6 2)))

(test-equal "a command with output does not jump"
  (list 2 #t)
  (with-temp-buffer
    (insert "abcde\nfghij")
    (goto-char 1)
    (set!eshell-last-input-start (point-marker))
    (goto-char 6)
    (set!eshell-last-input-end (point-marker))
    (goto-char 8)
    (set!eshell-last-output-end (point-marker))
    (set!eshell-last-command-status 0)
    (parameterize ((*eshell-review-quick-commands* #f))
      (add-hook *pre-command-hook* eshell-smart-display-move #f #t)
      (goto-char 2)
      (eshell-smart-maybe-jump-to-end)
      (list (point)
            (if (memq eshell-smart-display-move
                      (hook-value *pre-command-hook*)) #t #f)))))

;;------------------------------------------------------------------
;; Smart movement on an insertion command.
;;------------------------------------------------------------------

(define (display-move pt event command prefix)
  (with-temp-buffer
    (insert "out\ncmd\n")
    (set!eshell-last-input-start
     (begin (goto-char 5) (point-marker)))
    (set!eshell-last-input-end
     (begin (goto-char 9) (point-marker)))
    (set!eshell-last-output-end
     (begin (goto-char 4) (point-marker)))
    (set!eshell-foreground-command #f)
    (parameterize ((*eshell-smart-space-goes-to-end* #t)
                   (*eshell-smart-display-navigate-list* '(yank))
                   (*this-command* command)
                   (*last-command-event* event)
                   (current-prefix-arg prefix))
      (add-hook *pre-command-hook* eshell-smart-display-move #f #t)
      (goto-char pt)
      (eshell-smart-display-move)
      (list (point)
            (*this-command*)
            (if (memq eshell-smart-display-move
                      (hook-value *pre-command-hook*)) #t #f)))))

(test-equal "SPACE in the output asks for scroll-up"
  (list 2 scroll-up #t)
  (display-move 2 32 self-insert-command #f))

(test-equal "a self-inserting key jumps to the end and disables smart display"
  (list 9 self-insert-command #f)
  (display-move 2 #\a self-insert-command #f))

(test-equal "a prefix argument clears smart display without moving"
  (list 2 self-insert-command #f)
  (display-move 2 #\a self-insert-command '(4)))

(test-equal "typing inside the input region clears smart display"
  (list 6 self-insert-command #f)
  (display-move 6 #\a self-insert-command #f))

(test-equal "a navigation command jumps to the end"
  (list 9 yank #f)
  (display-move 2 #\a yank #f))

(test-end "schemacs_eshell_em_smart")
