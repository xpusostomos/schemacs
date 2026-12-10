;; Tests for `(schemacs winner)` - GNU Emacs's `lisp/winner.el`: the
;; configuration snapshot (`winner-conf'), restoring (`winner-set'), the
;; undo/redo commands over the per-frame ring, and the keymap installer.
;;----------------------------------------------------------------------

(import
 (scheme base)
 (scheme write)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) setvbuf)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame)
       *current-frame* *current-buffer* *default-frame-alist* new-frame
       frame-selected-window selected-window window-list window-buffer
       set-window-buffer! window-live-p select-window)
 (only (schemacs window)
       split-window-right delete-window)
 (only (schemacs buffer) get-buffer-create)
 (only (schemacs subr) error-message-string)
 (only (schemacs simple) *this-command* *last-command*)
 (only (schemacs cus-edit) customize-set-variable)
 (only (schemacs keymap) lookup-key)
 (only (schemacs character) kbd)
 (only (schemacs winner)
       winner-mode winner-mode-variable winner-undo winner-redo
       winner-conf winner-set winner-ring winner-sorted-window-list
       winner-win-data winner-save-old-configurations
       winner-modified-list winner-currents winner-ring-alist
       winner-point-alist winner-last-command winner-last-frames
       winner-undo-frame winner-pending-undo-ring winner-undo-counter
       winner-undone-data
       winner-mode-map *winner-boring-buffers* *winner-dont-bind-my-keys*))

(setvbuf (current-output-port) 'none)

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define (frame-with name)
  (new-frame (get-buffer-create name) 24 80))

(define (in-frame frame thunk)
  (parameterize ((*current-frame* frame)
                 (*current-buffer* #f)
                 (*this-command* 'winner-test-command)
                 (*last-command* #f))
    (thunk)))

(define (reset-winner!)
  ;; The mode's state is global variables; each test starts clean.
  (winner-mode -1)
  (set! winner-modified-list '())
  (set! winner-currents '())
  (set! winner-ring-alist '())
  (set! winner-point-alist '())
  (set! winner-last-command #f)
  (set! winner-last-frames '())
  (set! winner-undo-frame #f)
  (set! winner-pending-undo-ring #f)
  (set! winner-undo-counter 0)
  (set! winner-undone-data '()))

(test-begin "schemacs_winner")

;;----------------------------------------------------------------------
;; The snapshot - `winner-sorted-window-list', `winner-win-data', `winner-conf'
;;----------------------------------------------------------------------

(test-equal '(#t #t #t)
  (in-frame
   (frame-with "wsnap")
   (lambda ()
     (let* ((frame (*current-frame*))
            (left (frame-selected-window frame))
            (right (split-window-right #f left)))
       (select-window left)
       (let* ((sorted (winner-sorted-window-list))
              (data (winner-win-data))
              (conf (winner-conf)))
         (list (eq? (car sorted) left)
               (eq? (cadr sorted) right)
               (and (= 2 (length data))
                    (eq? (cdr (car data)) (window-buffer left)))))))))

(test-equal #t
  (in-frame
   (frame-with "wconf")
   (lambda ()
     (let ((conf (winner-conf)))
       (and conf
            (= (length (cdr conf)) 1))))))

;;----------------------------------------------------------------------
;; `winner-set' - restoring a saved configuration
;;----------------------------------------------------------------------

(test-equal '(#t #t)
  (in-frame
   (frame-with "wset")
   (lambda ()
     (reset-winner!)
     (let* ((frame (*current-frame*))
            (left (frame-selected-window frame))
            (right (split-window-right #f left)))
       (select-window left)
       (let ((conf (winner-conf)))
         (set! winner-point-alist '())
         (delete-window right)
         (winner-set conf)
         (list (= 2 (length (window-list #f 0)))
               (window-live-p left)))))))

;; A window showing a "boring" buffer is deleted by the restore.
(test-equal '(1 #t)
  (in-frame
   (frame-with "wboring")
   (lambda ()
     (reset-winner!)
     (parameterize ((*winner-boring-buffers* '("boring-buffer")))
       (let* ((frame (*current-frame*))
              (left (frame-selected-window frame))
              (right (split-window-right #f left)))
         (set-window-buffer! right (get-buffer-create "boring-buffer"))
         (select-window left)
         (let ((conf (winner-conf)))
           (set! winner-point-alist '())
           (delete-window right)
           (let ((possible (winner-set conf)))
             (list (length (window-list #f 0)) possible))))))))

;;----------------------------------------------------------------------
;; `winner-undo' and `winner-redo' over the mode's ring
;;----------------------------------------------------------------------

(test-equal '(#t #t #t #t #t)
  (in-frame
   (frame-with "wundo")
   (lambda ()
     (reset-winner!)
     (winner-mode 1)
     (let* ((frame (*current-frame*))
            (one (frame-selected-window frame)))
       ;; One window (L1) saved as the first configuration.
       (set! winner-modified-list (list frame))
       (*this-command* 'cmd-one)
       (winner-save-old-configurations)
       ;; Two windows (L2) saved as the second.
       (let ((two (split-window-right #f one)))
         (set! winner-modified-list (list frame))
         (*this-command* 'cmd-two)
         (winner-save-old-configurations)
         (select-window one)
         ;; Undo #1: back to one window.
         (let ((before-undo (length (window-list #f 0))))
           (*this-command* 'winner-undo)
           (*last-command* 'cmd-two)
           (winner-undo)
           (let ((after-undo (length (window-list #f 0))))
             ;; Undo #2: nothing further is kept (ring exhausted).
             (*last-command* winner-undo)
             (*this-command* winner-undo)
             (winner-undo)
             (let ((after-undo2 (length (window-list #f 0))))
               ;; Redo restores the two-window configuration.
               (*last-command* winner-undo)
               (*this-command* 'winner-redo)
               (winner-redo)
               (list (= before-undo 2)
                     (= after-undo 1)
                     (= after-undo2 1)
                     (= (length (window-list #f 0)) 2)
                     (window-live-p two))))))))))

;; The undo command refuses while the mode is off.
(test-equal "Winner mode is turned off"
  (in-frame
   (frame-with "woff")
   (lambda ()
     (reset-winner!)
     (guard (e (else (error-message-string e)))
       (winner-undo)
       #f))))

;;----------------------------------------------------------------------
;; The mode and its keymap
;;----------------------------------------------------------------------

(test-equal '(#t #f)
  (in-frame
   (frame-with "wmode")
   (lambda ()
     (reset-winner!)
     (winner-mode 1)
     (let ((on (winner-mode-variable)))
       (winner-mode -1)
       (list on (winner-mode-variable))))))

;; The default keys are installed when the file loads (`setopt' runs the
;; option's `:set'); turning the option on removes them.
(test-equal '(#t #t)
  (in-frame
   (frame-with "wkeys")
   (lambda ()
     (let ((bound (lookup-key winner-mode-map (kbd "C-c <left>"))))
       (customize-set-variable '*winner-dont-bind-my-keys* #t)
       (let ((unbound (lookup-key winner-mode-map (kbd "C-c <left>"))))
         (customize-set-variable '*winner-dont-bind-my-keys* #f)
         (list (eq? bound winner-undo)
               (eq? unbound 'undefined)))))))

(test-assert (eq? (lookup-key winner-mode-map (kbd "C-c <right>"))
                  winner-redo))

(test-end "schemacs_winner")
