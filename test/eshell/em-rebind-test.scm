;; Tests for `(schemacs eshell em-rebind)': GNU Emacs's `lisp/eshell/em-rebind.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`), loading `em-rebind`.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr) with-temp-buffer error-message-string add-hook
              remove-hook)
        (only (schemacs buffer)
              current-buffer buffer-local-value local-variable-p hook-value
              use-local-map current-local-map)
        (only (schemacs editfns)
              insert point point-max goto-char point-marker buffer-string)
        (only (schemacs character) kbd)
        (only (schemacs keymap)
              lookup-key keymap-parent make-sparse-keymap set-keymap-parent
              define-key)
        (only (schemacs cmds) beginning-of-line)
        (only (schemacs simple) *this-command* self-insert-command)
        (only (schemacs command) define-command)
        (only (schemacs frame) *pre-command-hook* *post-command-hook*)
        (only (schemacs eshell esh-mode)
              *eshell-non-interactive-p* eshell-mode-map eshell-mode-hook
              eshell-last-output-end set!eshell-last-output-end
              eshell-kill-input)
        (only (schemacs eshell em-rebind)
              eshell-rebind-load-hook *eshell-rebind-keys-alist*
              eshell-rebind-keys-alist set!eshell-rebind-keys-alist
              *eshell-confine-point-to-input* *eshell-error-if-move-away*
              *eshell-remap-previous-input* *eshell-cannot-leave-input-list*
              eshell-rebind-mode-map eshell-rebind-mode
              eshell-input-keymap set!eshell-input-keymap
              eshell-previous-point set!eshell-previous-point
              eshell-lock-keymap set!eshell-lock-keymap
              eshell-rebind-initialize eshell-lock-local-map
              eshell-save-previous-point eshell-point-within-input-p
              eshell-rebind-input-map eshell-setup-input-keymap
              eshell-delete-backward-char eshell-delchar-or-maybe-eof))

(test-begin "schemacs_eshell_em_rebind")

(test-equal "option defaults"
  (list '()
        (list (cons (kbd "C-d") 'eshell-delchar-or-maybe-eof)
              (cons (kbd "<backspace>") 'eshell-delete-backward-char)
              (cons (kbd "<delete>") 'eshell-delete-backward-char)
              (cons (kbd "C-w") 'backward-kill-word)
              (cons (kbd "C-u") 'eshell-kill-input))
        #t #t #t 42)
  (list (hook-value eshell-rebind-load-hook)
        (eshell-rebind-keys-alist)
        (*eshell-confine-point-to-input*)
        (*eshell-error-if-move-away*)
        (*eshell-remap-previous-input*)
        (length (*eshell-cannot-leave-input-list*))))

(test-equal "eshell-rebind-mode-map binds the lock command"
  'eshell-lock-local-map
  (lookup-key eshell-rebind-mode-map (kbd "C-c M-l")))

;;------------------------------------------------------------------
;; Initialization and the input keymap.
;;------------------------------------------------------------------

(test-equal "eshell-rebind-initialize installs local state and hooks"
  (list #t #t #t #t #t #t #f)
  (with-temp-buffer
    (parameterize ((*eshell-non-interactive-p* #f))
      (eshell-rebind-initialize))
    (list (if (local-variable-p eshell-mode-hook (current-buffer)) #t #f)
          (if (memq eshell-setup-input-keymap
                    (hook-value eshell-mode-hook)) #t #f)
          (if (local-variable-p 'eshell-previous-point (current-buffer)) #t #f)
          (if (memq eshell-save-previous-point
                    (hook-value *pre-command-hook*)) #t #f)
          (if (memq eshell-rebind-input-map
                    (hook-value *post-command-hook*)) #t #f)
          (if (local-variable-p 'eshell-lock-keymap (current-buffer)) #t #f)
          (eshell-lock-keymap))))

(test-equal "eshell-rebind-initialize does nothing when non-interactive"
  (list #f #f #f)
  (with-temp-buffer
    (parameterize ((*eshell-non-interactive-p* #t))
      (eshell-rebind-initialize))
    (list (local-variable-p 'eshell-previous-point (current-buffer))
          (if (memq eshell-setup-input-keymap
                    (hook-value eshell-mode-hook)) #t #f)
          (if (memq eshell-save-previous-point
                    (hook-value *pre-command-hook*)) #t #f))))

(test-equal "eshell-setup-input-keymap builds the parented input map"
  (list 'eshell-delchar-or-maybe-eof
        'eshell-delete-backward-char
        'eshell-delete-backward-char
        'backward-kill-word
        'eshell-kill-input
        #t)
  (with-temp-buffer
    (eshell-setup-input-keymap)
    (list (lookup-key (eshell-input-keymap) (kbd "C-d"))
          (lookup-key (eshell-input-keymap) (kbd "<backspace>"))
          (lookup-key (eshell-input-keymap) (kbd "<delete>"))
          (lookup-key (eshell-input-keymap) (kbd "C-w"))
          (lookup-key (eshell-input-keymap) (kbd "C-u"))
          (eq? (keymap-parent (eshell-input-keymap)) eshell-mode-map))))

;;------------------------------------------------------------------
;; Locking the local map, previous point, and the input predicate.
;;------------------------------------------------------------------

(test-equal "eshell-lock-local-map locks and unlocks the local keymap"
  (list #t #t #t #f #t)
  (with-temp-buffer
    (set!eshell-input-keymap (make-sparse-keymap))
    (set!eshell-lock-keymap #f)
    (use-local-map eshell-mode-map)
    (eshell-lock-local-map #f)
    (let ((a (eq? (current-local-map) eshell-mode-map))
          (b (eshell-lock-keymap)))
      (eshell-lock-local-map #f)
      (let ((c (eq? (current-local-map) (eshell-input-keymap)))
            (d (eshell-lock-keymap)))
        (eshell-lock-local-map '(4))
        (list a b c d (eq? (current-local-map) eshell-mode-map))))))

(test-equal "eshell-save-previous-point records point"
  4
  (with-temp-buffer
    (insert "abcde")
    (goto-char 4)
    (eshell-save-previous-point)
    (eshell-previous-point)))

(define (pwi text pt output-end pos remap)
  (with-temp-buffer
    (insert text)
    (set!eshell-last-output-end
     (begin (goto-char output-end) (point-marker)))
    (parameterize ((*eshell-remap-previous-input* remap))
      (goto-char pt)
      (eshell-point-within-input-p pos))))

(test-equal "eshell-point-within-input-p (Emacs-measured)"
  (list #f #f #f #f #f 9)
  (list (pwi "out\ncmd\n" 6 9 6 #t)
        (pwi "out\ncmd\n" 6 9 2 #t)
        (pwi "out\ncmd\n" 6 9 8 #t)
        (pwi "out\ncmd\n" 6 9 6 #f)
        (pwi "out\ncmd\n" 5 9 5 #t)
        (pwi "out\ncmd\n" 6 9 9 #t)))

;;------------------------------------------------------------------
;; Re-selecting the input map after a command.
;;------------------------------------------------------------------

(define (rim pt prev cmd lock confine)
  (with-temp-buffer
    (insert "abcdefghij")
    (set!eshell-last-output-end
     (begin (goto-char 6) (point-marker)))
    (set!eshell-previous-point prev)
    (set!eshell-input-keymap (make-sparse-keymap))
    (set!eshell-lock-keymap lock)
    (use-local-map eshell-mode-map)
    (parameterize ((*eshell-confine-point-to-input* confine)
                   (*eshell-error-if-move-away* #f)
                   (*eshell-remap-previous-input* #t)
                   (*this-command* cmd))
      (goto-char pt)
      (eshell-rebind-input-map)
      (list (if (eq? (current-local-map) (eshell-input-keymap)) #t #f)
            (if (eq? (current-local-map) eshell-mode-map) #t #f)
            (point)))))

(test-equal "eshell-rebind-input-map chooses the map by point and confines moves"
  (list '(#t #f 7)
        '(#f #t 2)
        '(#t #f 6)
        '(#f #t 2)
        '(#f #t 2)
        '(#f #t 2))
  (list (rim 7 7 self-insert-command #f #t)
        (rim 2 2 self-insert-command #f #t)
        (rim 2 7 beginning-of-line #f #t)
        (rim 2 7 beginning-of-line #f #f)
        (rim 2 7 self-insert-command #f #t)
        (rim 2 7 beginning-of-line #t #t)))

;;------------------------------------------------------------------
;; Deleting characters at the input boundary.
;;------------------------------------------------------------------

(define (dbc text pt n)
  (with-temp-buffer
    (insert text)
    (set!eshell-last-output-end
     (begin (goto-char 4) (point-marker)))
    (goto-char pt)
    (eshell-delete-backward-char n)
    (list (buffer-string) (point))))

(test-equal "eshell-delete-backward-char only deletes inside the input"
  (list '("abcef" 4) '("abcdef" 4) '("abcef" 4))
  (list (dbc "abcdef" 5 1)
        (dbc "abcdef" 4 1)
        (dbc "abcdef" 5 #f)))

(define (dce text pt arg)
  (with-temp-buffer
    (insert text)
    (set!eshell-last-output-end
     (begin (goto-char 4) (point-marker)))
    (goto-char pt)
    (eshell-delchar-or-maybe-eof arg)
    (list (buffer-string) (point))))

(test-equal "eshell-delchar-or-maybe-eof deletes forward off end-of-buffer"
  (list '("abcef" 4) '("abcde" 6))
  (list (dce "abcdef" 4 1)
        (dce "abcdef" 6 1)))

(test-equal "at end of buffer with no input it only beeps"
  (list '("abcdef" 7))
  (list (with-temp-buffer
          (insert "abcdef")
          (set!eshell-last-output-end
           (begin (goto-char 4) (point-marker)))
          (goto-char (point-max))
          (eshell-delchar-or-maybe-eof 1)
          (list (buffer-string) (point)))))

(test-end "schemacs_eshell_em_rebind")
